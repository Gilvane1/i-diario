Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # In the development environment your application's code is reloaded on
  # every request. This slows down response time but is perfect for development
  # since you don't have to restart the web server when you make code changes.
  # Educora: EDUCORA_MODO_RAPIDO=1 (demonstração/uso local) carrega o código uma vez só, sem
  # verificar arquivos a cada requisição (lento quando o código está no disco do Windows) e sem Bullet.
  # Alterar código exige reiniciar os contêineres. Padrão do projeto: desligado.
  educora_fast = ENV['EDUCORA_MODO_RAPIDO'] == '1'
  config.cache_classes = educora_fast

  config.assets.js_compressor = false
  # Do not eager load code on boot.
  config.eager_load = educora_fast

  # Show full error reports and disable caching.
  # Educora: EDUCORA_ESCONDER_ERROS=1 (servidor acessível pela internet) mostra a página de erro padrão,
  # sem detalhes técnicos (código, consultas, variáveis).
  config.consider_all_requests_local       = ENV['EDUCORA_ESCONDER_ERROS'] != '1'
  config.action_controller.perform_caching = false

  # Don't care if the mailer can't send.
  config.action_mailer.raise_delivery_errors = false

  # Print deprecation notices to the Rails logger.
  config.active_support.deprecation = :log

  # Raise an error on page load if there are pending migrations.
  config.active_record.migration_error = :page_load

  # Debug mode disables concatenation and preprocessing of assets.
  # This option may cause significant delays in view rendering with a large
  # number of complex assets.
  config.assets.debug = false

  # Adds additional error checking when serving assets at runtime.
  # Checks for improperly declared sprockets dependencies.
  # Raises helpful error messages.
  config.assets.raise_runtime_errors = true

  config.assets.quiet = true

  # Raises error for missing translations
  # config.action_view.raise_on_missing_translations = true

  config.action_mailer.default_url_options = { :host => 'localhost:3000' }
  config.action_mailer.delivery_method = :letter_opener_web
  config.action_mailer.smtp_settings = { :address => "localhost", :port => 1025 }

  config.file_watcher = educora_fast ? ActiveSupport::FileUpdateChecker : ActiveSupport::EventedFileUpdateChecker

  # Bullet configuration
  config.after_initialize do
    Bullet.enable = !educora_fast
    Bullet.alert = false
    Bullet.console = true
    Bullet.rails_logger = true
  end
end
