module Educora
  module DailySchedule
    # Chamado a cada minuto pelo Educora::ScheduleTickWorker.
    # - No horário configurado (06:00 local), dispara a grade do dia de cada rede.
    # - Depois disso e até o limite do dia, a cada 10 minutos, procura alterações.
    # Execuções concorrentes são barradas por trava no Redis e, em último caso,
    # pela chave única de cada envio no banco.
    module Scheduler
      CHANGE_INTERVAL_MINUTES = 10

      module_function

      def tick(now = Time.current)
        return [] unless Config.daily_schedule_enabled?

        local = now.in_time_zone(Config.time_zone)
        Entity.active.map do |entity|
          entity.using_connection { run_for(entity, local) }
        end
      end

      def run_for(entity, local)
        lock_key = "educora:grade:tick:#{entity.id}"
        return :locked unless acquire(lock_key, 280)

        begin
          date = local.to_date
          mode = Config.whatsapp_mode
          daily_at = at(local, Config.daily_schedule_time)
          until_at = at(local, Config.changes_until)
          return :before_time if local < daily_at

          done_key = "educora:grade:daily:#{entity.id}:#{date.iso8601}:#{mode}"
          unless redis_get(done_key)
            outcomes = Dispatcher.new.run_daily(date)
            redis_set(done_key, Time.current.to_i, 2.days.to_i)
            log(entity, "grade do dia #{date}: #{summarize(outcomes)}")
            return :daily
          end

          return :after_hours if local > until_at

          change_key = "educora:grade:changes:#{entity.id}:#{date.iso8601}:#{mode}"
          return :waiting if redis_get(change_key)

          outcomes = Dispatcher.new.run_changes(date)
          redis_set(change_key, Time.current.to_i, CHANGE_INTERVAL_MINUTES.minutes.to_i - 30)
          log(entity, "alterações #{date}: #{summarize(outcomes)}") if outcomes.any?
          :changes
        ensure
          release(lock_key)
        end
      end

      def at(local, hhmm)
        hour, minute = hhmm.split(':').map(&:to_i)
        local.change(hour: hour, min: minute, sec: 0)
      end

      def summarize(outcomes)
        return 'nenhum destinatário' if outcomes.empty?

        outcomes.group_by(&:status).map { |status, list| "#{status}=#{list.size}" }.join(', ')
      end

      def log(entity, text)
        Rails.logger.info("[Educora Grade] rede=#{entity.id} #{text}")
      end

      def acquire(key, ttl)
        Sidekiq.redis { |r| r.set(key, '1', nx: true, ex: ttl) }
      end

      def release(key)
        Sidekiq.redis { |r| r.del(key) }
      end

      def redis_get(key)
        Sidekiq.redis { |r| r.get(key) }
      end

      def redis_set(key, value, ttl)
        Sidekiq.redis { |r| r.set(key, value.to_s, ex: [ttl.to_i, 60].max) }
      end
    end
  end
end
