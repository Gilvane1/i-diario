module Educora
  # Horário de uma aula (número da aula) em uma escola e turno.
  class LessonTime < ActiveRecord::Base
    belongs_to :unity

    validates :unity_id, :period, :lesson_number, :start_time, :end_time, presence: true
    validates :lesson_number, numericality: { only_integer: true, greater_than: 0, less_than: 20 }
    validates :lesson_number, uniqueness: { scope: [:unity_id, :period] }
    validate :end_after_start

    scope :ordered, -> { order(:period, :lesson_number) }

    def self.lookup(unity_id, period)
      where(unity_id: unity_id, period: period.to_s).index_by(&:lesson_number)
    end

    private

    def end_after_start
      return if start_time.blank? || end_time.blank?

      errors.add(:end_time, 'deve ser depois do início') if end_time.strftime('%H%M') <= start_time.strftime('%H%M')
    end
  end
end
