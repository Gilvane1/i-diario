module Educora
  # Preferência do professor para receber a grade do dia pelo WhatsApp (desligada por padrão).
  class TeacherNotificationSetting < ActiveRecord::Base
    belongs_to :user

    validates :user_id, presence: true, uniqueness: true

    def self.for(user)
      find_or_initialize_by(user_id: user.id)
    end
  end
end
