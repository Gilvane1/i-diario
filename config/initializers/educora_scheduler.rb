# Inicia o "relógio" da Educora quando um processo Sidekiq que atende a fila "default" sobe.
# Pode ser desligado com EDUCORA_SCHEDULER=off.
if defined?(Sidekiq) && ENV.fetch('EDUCORA_SCHEDULER', 'on') != 'off'
  Sidekiq.configure_server do |config|
    config.on(:startup) do
      queues = Array(config[:queues]).map { |q| Array(q).first.to_s }
      Educora::ScheduleTickWorker.ensure_running if queues.empty? || queues.include?('default')
    end
  end
end
