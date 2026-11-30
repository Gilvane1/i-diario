require 'digest'

module Educora
  module DailySchedule
    # Envio diário e avisos de alteração. Usa o Builder (mesma lógica da simulação)
    # e o WhatsappGateway (unicidade no banco + modos simulação/teste/produção).
    class Dispatcher
      Outcome = Struct.new(:teacher_id, :teacher_name, :status, :detail, :delivery_id, keyword_init: true)

      def initialize(gateway: WhatsappGateway.new, network_key: self.class.current_network_key)
        @gateway = gateway
        @network_key = network_key
      end

      def self.current_network_key
        entity = Entity.current rescue nil
        entity ? "rede-#{entity.id}" : 'rede-local'
      end

      # Professores que ativaram o aviso (um destinatário por professor).
      def recipients(only_teacher_id: nil)
        settings = Educora::TeacherNotificationSetting.where(daily_schedule_enabled: true).includes(:user).to_a
        users = settings.map(&:user).compact.select { |u| u.teacher_id.present? }
        users = users.select { |u| u.teacher_id.to_i == only_teacher_id.to_i } if only_teacher_id
        users.group_by(&:teacher_id).map do |_teacher_id, list|
          list.find { |u| Phone.valid?(u.phone) } || list.first
        end
      end

      def run_daily(date, only_teacher_id: nil)
        recipients(only_teacher_id: only_teacher_id).map { |user| daily_for(user, date.to_date) }
      end

      def run_changes(date, only_teacher_id: nil)
        recipients(only_teacher_id: only_teacher_id).map { |user| changes_for(user, date.to_date) }.compact
      end

      def preview(teacher, date)
        result = Builder.new(teacher, date.to_date).call
        message = result.empty? ? nil : Formatter.daily(result, first_name: first_name_for(teacher))
        [result, message]
      end

      def first_name_for(teacher, user = nil)
        name = user&.first_name.presence || teacher&.name.to_s
        first = name.to_s.strip.split(/\s+/).first.to_s
        first.empty? ? 'professor(a)' : first.mb_chars.capitalize.to_s
      end

      private

      def daily_for(user, date)
        teacher = user.teacher
        result = Builder.new(teacher, date).call
        key = WhatsappGateway.unique_key(@network_key, 'daily', @gateway.mode, teacher.id, date.iso8601)

        if result.empty?
          # Não envia nada, mas guarda a grade vazia como referência para avisos de alteração.
          delivery = @gateway.register(
            unique_key: key, purpose: 'daily_schedule', network_key: @network_key, reference_date: date,
            teacher_id: teacher.id, user_id: user.id, phone: user.phone, message: nil,
            snapshot: result.snapshot
          )
          @gateway.skip(delivery.id, "Sem envio: #{result.reason}") if delivery
          return Outcome.new(teacher_id: teacher.id, teacher_name: teacher.name, status: 'no_lessons',
                             detail: result.reason, delivery_id: delivery&.id)
        end

        message = Formatter.daily(result, first_name: first_name_for(teacher, user))
        delivery = @gateway.register(
          unique_key: key, purpose: 'daily_schedule', network_key: @network_key, reference_date: date,
          teacher_id: teacher.id, user_id: user.id, phone: user.phone, message: message,
          snapshot: result.snapshot
        )
        unless delivery
          existing = Educora::WhatsappDelivery.find_by(unique_key: key)
          return Outcome.new(teacher_id: teacher.id, teacher_name: teacher.name, status: 'already_registered',
                             detail: existing&.status_label, delivery_id: existing&.id)
        end

        delivered = @gateway.deliver(delivery.id, user.phone)
        Outcome.new(teacher_id: teacher.id, teacher_name: teacher.name, status: delivered&.status || 'skipped',
                    detail: delivered&.error, delivery_id: delivery.id)
      end

      def changes_for(user, date)
        teacher = user.teacher
        baseline = last_notified_snapshot(teacher.id, date)
        return nil if baseline.nil? # o aviso da manhã ainda não foi processado para este professor

        result = Builder.new(teacher, date).call
        current = result.snapshot
        diff = Diff.new(baseline, current)
        return nil if diff.empty?

        message = Formatter.change(diff, date: date, first_name: first_name_for(teacher, user))
        fingerprint = Digest::SHA1.hexdigest(current.to_json)[0, 16]
        key = WhatsappGateway.unique_key(@network_key, 'change', @gateway.mode, teacher.id, date.iso8601, fingerprint)
        delivery = @gateway.register(
          unique_key: key, purpose: 'schedule_change', network_key: @network_key, reference_date: date,
          teacher_id: teacher.id, user_id: user.id, phone: user.phone, message: message, snapshot: current
        )
        return nil unless delivery

        delivered = @gateway.deliver(delivery.id, user.phone)
        Outcome.new(teacher_id: teacher.id, teacher_name: teacher.name, status: delivered&.status || 'skipped',
                    detail: delivered&.error, delivery_id: delivery.id)
      end

      # Última grade efetivamente avisada (ou simulada) ao professor naquela data, no modo atual.
      # Professor sem aula às 6h, mas que já teve a rotina da manhã executada, parte de uma grade vazia.
      def last_notified_snapshot(teacher_id, date)
        scope = Educora::WhatsappDelivery.where(network_key: @network_key, teacher_id: teacher_id,
                                                reference_date: date, mode: @gateway.mode)
        last = scope.where(status: %w[accepted simulated uncertain]).order(:created_at).last
        return last.snapshot_data if last && last.snapshot_data&.key?('lessons')

        # Rotina da manhã rodou, mas o professor não recebeu grade (sem aula ou sem telefone):
        # a referência é a grade registrada naquele momento.
        skipped = scope.where(status: 'skipped', purpose: 'daily_schedule').order(:created_at).last
        return nil unless skipped

        skipped.message.nil? ? skipped.snapshot_data : nil
      end
    end
  end
end
