module Educora
  # "Relógio" da Educora: roda a cada minuto e se reagenda.
  # O lock until_executing garante no máximo um tique aguardando na fila, mesmo com vários
  # processos Sidekiq iniciando juntos.
  class ScheduleTickWorker
    include Sidekiq::Worker

    INTERVAL = 60

    sidekiq_options queue: 'default',
                    retry: false,
                    dead: false,
                    unique: :until_executing,
                    unique_args: ->(_args) { [] },
                    on_conflict: :log

    def perform
      Educora::DailySchedule::Scheduler.tick
    rescue StandardError => e
      Rails.logger.error("[Educora Grade] falha no tique: #{e.class}: #{e.message.to_s[0, 200]}")
    ensure
      self.class.perform_in(INTERVAL)
    end

    def self.ensure_running
      perform_async
    end
  end
end
