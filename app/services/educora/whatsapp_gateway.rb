module Educora
  # Registra e envia mensagens de WhatsApp com proteção contra duplicidade:
  #  1. register: INSERT ... ON CONFLICT (unique_key) DO NOTHING — duas execuções simultâneas
  #     geram um único registro.
  #  2. claim: UPDATE ... WHERE status = 'pending' RETURNING — só uma execução "pega" o envio.
  #  3. deliver: chama a W-API conforme o modo (simulação, teste controlado ou produção).
  class WhatsappGateway
    def initialize(client: WApiClient.new, mode: Config.whatsapp_mode, test_phone: Config.test_phone,
                   logger: Rails.logger)
      @client = client
      @mode = mode
      @test_phone = Phone.normalize(test_phone)
      @logger = logger
    end

    attr_reader :mode

    def self.unique_key(*parts)
      parts.map(&:to_s).join(':')
    end

    # Devolve o registro criado, ou nil se a chave já existia (envio já registrado antes).
    def register(unique_key:, purpose:, network_key:, reference_date:, teacher_id:, user_id:,
                 phone:, message:, snapshot:)
      now = Time.current
      destination = destination_for(phone)
      attrs = {
        unique_key: unique_key, purpose: purpose, mode: @mode, network_key: network_key,
        reference_date: reference_date, teacher_id: teacher_id, user_id: user_id,
        status: 'pending', masked_destination: Phone.mask(destination), message: message,
        snapshot: snapshot.to_json, attempts: 0, created_at: now, updated_at: now
      }

      columns = attrs.keys
      values = columns.map { |c| WhatsappDelivery.connection.quote(attrs[c]) }
      sql = <<-SQL
        INSERT INTO educora_whatsapp_deliveries (#{columns.join(', ')})
        VALUES (#{values.join(', ')})
        ON CONFLICT (unique_key) DO NOTHING
        RETURNING id
      SQL
      id = WhatsappDelivery.connection.select_value(sql)
      id && WhatsappDelivery.find(id)
    end

    # Processa um envio pendente. Seguro para chamadas concorrentes.
    def deliver(delivery_id, phone)
      claimed = claim(delivery_id)
      return nil unless claimed

      if claimed.mode != 'test' && Phone.normalize(phone).blank?
        return finish(claimed, status: 'skipped', error: 'Telefone do professor ausente ou inválido')
      end

      if claimed.mode == 'simulation'
        return finish(claimed, status: 'simulated', error: nil)
      end

      destination = claimed.mode == 'test' ? @test_phone : Phone.normalize(phone)
      if destination.blank?
        return finish(claimed, status: 'skipped', error: 'Número de teste não configurado (EDUCORA_WHATSAPP_TEST_PHONE)')
      end

      result = @client.send_text(destination, claimed.message)
      log_attempt(claimed, result)
      finish(claimed, status: result.status, error: result.error, provider_message_id: result.message_id)
    end

    # Marca um registro pendente como "não enviado" (ex.: professor sem aula), sem chamar a API.
    def skip(delivery_id, reason)
      WhatsappDelivery.where(id: delivery_id, status: 'pending')
                      .update_all(status: 'skipped', error: reason.to_s[0, 500], updated_at: Time.current)
    end

    # Recoloca na fila um envio que falhou. Resultado incerto exige confirmação explícita
    # (a mensagem pode ter chegado ao professor).
    def requeue(delivery, confirm_uncertain: false)
      allowed = %w[failed]
      allowed << 'uncertain' if confirm_uncertain
      return false unless allowed.include?(delivery.status)

      WhatsappDelivery.where(id: delivery.id, status: allowed)
                      .update_all(status: 'pending', updated_at: Time.current) == 1
    end

    private

    def destination_for(phone)
      @mode == 'test' ? @test_phone : Phone.normalize(phone)
    end

    def claim(delivery_id)
      sql = <<-SQL
        UPDATE educora_whatsapp_deliveries
           SET status = 'processing', processing_started_at = now(),
               attempts = attempts + 1, updated_at = now()
         WHERE id = #{Integer(delivery_id)} AND status = 'pending'
        RETURNING id
      SQL
      id = WhatsappDelivery.connection.select_value(sql)
      id && WhatsappDelivery.find(id)
    end

    def finish(delivery, status:, error:, provider_message_id: nil)
      attrs = { status: status, error: error&.to_s&.slice(0, 500), updated_at: Time.current }
      attrs[:provider_message_id] = provider_message_id if provider_message_id.present?
      attrs[:accepted_at] = Time.current if status == 'accepted'
      delivery.update_columns(attrs)
      delivery
    end

    def log_attempt(delivery, result)
      # Sem telefone completo, token ou conteúdo da mensagem no log.
      @logger.info(
        "[Educora WhatsApp] envio=#{delivery.id} finalidade=#{delivery.purpose} modo=#{delivery.mode} " \
        "destino=#{delivery.masked_destination} resultado=#{result.status}" \
        "#{result.message_id.present? ? ' id_api=' + result.message_id.to_s[0, 40] : ''}" \
        "#{result.error.present? ? ' erro=' + result.error.to_s[0, 120] : ''}"
      )
    end
  end
end
