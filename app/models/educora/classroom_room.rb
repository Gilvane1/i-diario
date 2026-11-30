module Educora
  # Sala em que a turma tem aula (texto livre definido pela escola).
  class ClassroomRoom < ActiveRecord::Base
    belongs_to :classroom

    validates :classroom_id, presence: true, uniqueness: true
    validates :room, presence: true, length: { maximum: 60 }
  end
end
