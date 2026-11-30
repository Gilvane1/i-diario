module Educora
  # Substituição com período: a aula do quadro passa ao substituto entre start_date e end_date.
  class LessonSubstitution < ActiveRecord::Base
    belongs_to :lessons_board_lesson_weekday
    belongs_to :substitute_teacher, class_name: 'Teacher'

    validates :lessons_board_lesson_weekday_id, :substitute_teacher_id, :start_date, :end_date, presence: true
    validate :valid_period
    validate :substitute_differs_from_holder

    scope :kept, -> { where(discarded_at: nil) }
    scope :active_on, ->(date) { kept.where('start_date <= ? AND end_date >= ?', date, date) }

    def discard!
      update!(discarded_at: Time.current)
    end

    private

    def valid_period
      return if start_date.blank? || end_date.blank?

      errors.add(:end_date, 'deve ser igual ou posterior ao início') if end_date < start_date
    end

    def substitute_differs_from_holder
      holder_id = lessons_board_lesson_weekday&.teacher_discipline_classroom&.teacher_id
      return if holder_id.blank? || holder_id != substitute_teacher_id

      errors.add(:substitute_teacher_id, 'deve ser diferente do professor titular')
    end
  end
end
