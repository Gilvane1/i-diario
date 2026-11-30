module Educora
  # Configuração lida de variáveis de ambiente do servidor (nunca do banco nem do código).
  # Valores ausentes caem no modo mais seguro: simulação.
  module Config
    MODES = %w[simulation test production].freeze

    module_function

    def whatsapp_mode
      mode = ENV.fetch('EDUCORA_WHATSAPP_MODE', 'simulation').to_s.strip.downcase
      MODES.include?(mode) ? mode : 'simulation'
    end

    def test_phone
      ENV['EDUCORA_WHATSAPP_TEST_PHONE'].to_s.strip.presence
    end

    def wapi_base_url
      ENV.fetch('WAPI_BASE_URL', 'https://api.w-api.app').to_s.chomp('/')
    end

    def wapi_instance_id
      ENV['WAPI_INSTANCE_ID'].to_s.strip.presence
    end

    def wapi_token
      ENV['WAPI_TOKEN'].to_s.strip.presence
    end

    def wapi_timeout
      Integer(ENV.fetch('WAPI_TIMEOUT_SECONDS', '15'))
    rescue ArgumentError
      15
    end

    def daily_schedule_enabled?
      ENV.fetch('EDUCORA_DAILY_SCHEDULE_ENABLED', 'false').to_s.strip.casecmp('true').zero?
    end

    # Horário local do envio diário (HH:MM).
    def daily_schedule_time
      value = ENV.fetch('EDUCORA_DAILY_SCHEDULE_TIME', '06:00').to_s.strip
      value =~ /\A\d{2}:\d{2}\z/ ? value : '06:00'
    end

    # Até que horas avisar alterações feitas depois do envio da manhã.
    def changes_until
      value = ENV.fetch('EDUCORA_SCHEDULE_CHANGES_UNTIL', '22:00').to_s.strip
      value =~ /\A\d{2}:\d{2}\z/ ? value : '22:00'
    end

    def time_zone
      ActiveSupport::TimeZone[ENV.fetch('EDUCORA_TIME_ZONE', 'America/Sao_Paulo')] ||
        ActiveSupport::TimeZone['America/Sao_Paulo']
    end

    def summary
      {
        modo: whatsapp_mode,
        grade_diaria_ativa: daily_schedule_enabled?,
        horario_envio: daily_schedule_time,
        alteracoes_ate: changes_until,
        fuso: time_zone.tzinfo.name,
        numero_teste: Phone.mask(Phone.normalize(test_phone)),
        wapi_instancia_configurada: wapi_instance_id.present?,
        wapi_token_configurado: wapi_token.present?
      }
    end
  end
end
