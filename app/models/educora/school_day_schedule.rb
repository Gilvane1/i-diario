module Educora
  # Dia letivo extra (ex.: sábado) que segue a grade de um dia da semana do quadro de aulas.
  class SchoolDaySchedule < ActiveRecord::Base
    belongs_to :unity

    validates :unity_id, :date, :follows_weekday, presence: true
    validates :date, uniqueness: { scope: :unity_id }
    validates :follows_weekday, inclusion: { in: Workdays.list }
  end
end
