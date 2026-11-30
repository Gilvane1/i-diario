module Educora
  # Tela do professor: ativar/desativar o aviso, conferir o telefone e ver a prévia.
  class MySchedulesController < ApplicationController
    def show
      @navigation_item = 'accounts'
      load_page
    end

    def update
      setting = Educora::TeacherNotificationSetting.for(current_user)
      enabled = params[:daily_schedule_enabled].to_s == '1'
      setting.update!(daily_schedule_enabled: enabled)
      notice = enabled ? 'Aviso da grade do dia ativado.' : 'Aviso da grade do dia desativado.'
      notice += ' Atenção: cadastre um celular válido em "Meu perfil" para receber.' if enabled && !Educora::Phone.valid?(current_user.phone)
      redirect_to educora_my_schedule_path, notice: notice
    end

    private

    def load_page
      @teacher = current_user.teacher
      @setting = Educora::TeacherNotificationSetting.for(current_user)
      @phone = Educora::Phone.normalize(current_user.phone)
      @phone_valid = @phone.present?
      @date = parse_date(params[:data]) || Educora::Config.time_zone.today
      @mode = Educora::Config.whatsapp_mode
      return unless @teacher

      @result, @message = Educora::DailySchedule::Dispatcher.new.preview(@teacher, @date)
      @deliveries = Educora::WhatsappDelivery.where(teacher_id: @teacher.id).order(created_at: :desc).limit(10)
    end

    def parse_date(value)
      Date.parse(value.to_s) if value.present?
    rescue ArgumentError
      nil
    end
  end
end
