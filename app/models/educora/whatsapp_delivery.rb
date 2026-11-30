module Educora
  # Uma mensagem de WhatsApp da Educora. "accepted" = aceita pela W-API;
  # "delivered_at" só é preenchido com confirmação de entrega (webhook, ainda não configurado).
  class WhatsappDelivery < ActiveRecord::Base
    STATUSES = {
      'simulated' => 'Simulada (não enviada)',
      'pending' => 'Pendente',
      'processing' => 'Processando',
      'accepted' => 'Aceita pela W-API',
      'failed' => 'Falhou',
      'uncertain' => 'Resultado incerto (conferir antes de repetir)',
      'skipped' => 'Não enviada'
    }.freeze

    PURPOSES = {
      'daily_schedule' => 'Grade do dia',
      'schedule_change' => 'Alteração na grade'
    }.freeze

    MODES = {
      'simulation' => 'Simulação',
      'test' => 'Teste controlado',
      'production' => 'Produção'
    }.freeze

    belongs_to :teacher
    belongs_to :user

    validates :unique_key, :purpose, :mode, :network_key, :reference_date, :status, presence: true
    validates :status, inclusion: { in: STATUSES.keys }

    scope :for_date, ->(date) { where(reference_date: date) }
    scope :problems, -> { where(status: %w[failed uncertain pending processing]) }

    def status_label
      STATUSES[status] || status
    end

    def purpose_label
      PURPOSES[purpose] || purpose
    end

    def mode_label
      MODES[mode] || mode
    end

    def snapshot_data
      snapshot.present? ? JSON.parse(snapshot) : nil
    rescue JSON::ParserError
      nil
    end
  end
end
