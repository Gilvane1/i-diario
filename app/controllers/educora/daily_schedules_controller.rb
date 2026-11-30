module Educora
  # Tela da direção/secretaria: prévia da grade da escola, horários das aulas, salas,
  # substituições, dias letivos extras e acompanhamento dos envios.
  # Usa a mesma permissão do "Quadro de aulas".
  class DailySchedulesController < ApplicationController
    before_action :require_view_permission
    before_action :require_change_permission, except: :index
    before_action :load_unity

    def index
      @navigation_item = 'lessons_boards'
      @date = parse_date(params[:data]) || Educora::Config.time_zone.today
      @mode = Educora::Config.whatsapp_mode
      @can_change = can_change?
      return unless @unity

      @classrooms = Classroom.where(unity_id: @unity.id, year: @date.year).order(:description).to_a
      @rooms = Educora::ClassroomRoom.where(classroom_id: @classrooms.map(&:id)).index_by(&:classroom_id)
      @periods = @classrooms.map { |c| c.period.to_s }.reject(&:blank?).uniq.sort
      @times = Educora::LessonTime.where(unity_id: @unity.id).ordered.group_by(&:period)
      @board_lessons = board_lessons
      @teachers = teachers_of_unity
      @previews = @teachers.map { |teacher| preview_for(teacher) }
      @substitutions = Educora::LessonSubstitution.kept
                                                  .where(lessons_board_lesson_weekday_id: @board_lessons.map { |l| l[:id] })
                                                  .where('end_date >= ?', @date - 30)
                                                  .order(:start_date).includes(:substitute_teacher).to_a
      @extra_days = Educora::SchoolDaySchedule.where(unity_id: @unity.id).where('date >= ?', @date - 30).order(:date)
      @deliveries = Educora::WhatsappDelivery.where(reference_date: @date, teacher_id: @teachers.map(&:id))
                                             .order(:created_at).includes(:teacher)
      @all_teachers = Teacher.joins(:teacher_discipline_classrooms)
                             .where(teacher_discipline_classrooms: { year: @date.year, discarded_at: nil })
                             .distinct.order(:name)
    end

    def save_times
      period = params[:period].to_s
      (params[:times] || {}).each do |number, values|
        number = number.to_i
        next unless number.between?(1, 15)

        record = Educora::LessonTime.find_or_initialize_by(unity_id: @unity.id, period: period, lesson_number: number)
        if values[:start].blank? && values[:end].blank?
          record.destroy if record.persisted?
          next
        end
        record.assign_attributes(start_time: values[:start], end_time: values[:end], author_id: current_user.id)
        unless record.save
          return back_with_alert("#{number}ª aula: #{record.errors.full_messages.to_sentence}")
        end
      end
      back_with_notice('Horário das aulas salvo.')
    end

    def save_rooms
      allowed = Classroom.where(unity_id: @unity.id).pluck(:id)
      (params[:rooms] || {}).each do |classroom_id, room|
        classroom_id = classroom_id.to_i
        next unless allowed.include?(classroom_id)

        record = Educora::ClassroomRoom.find_or_initialize_by(classroom_id: classroom_id)
        if room.to_s.strip.empty?
          record.destroy if record.persisted?
        else
          record.update!(room: room.to_s.strip[0, 60], author_id: current_user.id)
        end
      end
      back_with_notice('Salas das turmas salvas.')
    end

    def create_substitution
      weekday_id = params[:lessons_board_lesson_weekday_id].to_i
      unless board_lessons.any? { |l| l[:id] == weekday_id }
        return back_with_alert('Aula não pertence a esta escola.')
      end

      substitution = Educora::LessonSubstitution.new(
        lessons_board_lesson_weekday_id: weekday_id, substitute_teacher_id: params[:substitute_teacher_id],
        start_date: params[:start_date], end_date: params[:end_date], reason: params[:reason].to_s[0, 200],
        author_id: current_user.id
      )
      if substitution.save
        back_with_notice('Substituição registrada. Professores já avisados hoje receberão a alteração.')
      else
        back_with_alert(substitution.errors.full_messages.to_sentence)
      end
    end

    def destroy_substitution
      substitution = Educora::LessonSubstitution.kept.find(params[:id])
      unless board_lessons.any? { |l| l[:id] == substitution.lessons_board_lesson_weekday_id }
        return back_with_alert('Substituição não pertence a esta escola.')
      end

      substitution.discard!
      back_with_notice('Substituição cancelada.')
    end

    def save_extra_day
      record = Educora::SchoolDaySchedule.find_or_initialize_by(unity_id: @unity.id, date: params[:date])
      record.assign_attributes(follows_weekday: params[:follows_weekday], author_id: current_user.id)
      if record.save
        back_with_notice('Dia letivo extra configurado.')
      else
        back_with_alert(record.errors.full_messages.to_sentence)
      end
    end

    def destroy_extra_day
      Educora::SchoolDaySchedule.where(unity_id: @unity.id, id: params[:id]).destroy_all
      back_with_notice('Dia letivo extra removido.')
    end

    def requeue
      delivery = Educora::WhatsappDelivery.find(params[:id])
      return back_with_alert('Envio de outra escola.') unless teachers_of_unity.map(&:id).include?(delivery.teacher_id)

      gateway = Educora::WhatsappGateway.new(mode: delivery.mode)
      if gateway.requeue(delivery, confirm_uncertain: params[:confirmar_incerto] == '1')
        gateway.deliver(delivery.id, delivery.user&.phone)
        back_with_notice("Envio ##{delivery.id}: #{delivery.reload.status_label}.")
      else
        back_with_alert('Este envio não pode ser repetido nesta situação. Resultado incerto exige confirmação.')
      end
    end

    private

    def can_change?
      current_user.admin? || current_user.can_change?('lessons_boards')
    end

    def require_view_permission
      return if current_user.admin? || current_user.can_show?('lessons_boards')

      redirect_to root_path, alert: 'Você não tem permissão para acessar a grade do dia.'
    end

    def require_change_permission
      return if can_change?

      redirect_to root_path, alert: 'Você não tem permissão para alterar a grade do dia.'
    end

    def administrator?
      current_user.admin? || current_user.reload_current_user_role&.role&.administrator?
    end

    def allowed_unities
      @allowed_unities ||=
        if administrator?
          Unity.ordered.to_a
        else
          [current_user_unity].compact
        end
    end

    def load_unity
      @unities = allowed_unities
      requested = params[:unity_id].presence || current_user_unity&.id
      @unity = @unities.find { |u| u.id == requested.to_i } || @unities.first
      return if @unity || action_name == 'index'

      redirect_to root_path, alert: 'Selecione uma escola no seu perfil.'
    end

    def board_lessons
      @board_lessons_cache ||= begin
        year = (parse_date(params[:data]) || Educora::Config.time_zone.today).year
        LessonsBoardLessonWeekday
          .joins(lessons_board_lesson: { lessons_board: { classrooms_grade: :classroom } })
          .joins(teacher_discipline_classroom: [:teacher, :discipline])
          .where(classrooms: { unity_id: @unity.id, year: year })
          .order('lessons_board_lesson_weekdays.weekday, lessons_board_lessons.lesson_number, classrooms.description')
          .pluck('lessons_board_lesson_weekdays.id', 'lessons_board_lesson_weekdays.weekday',
                 'lessons_board_lessons.lesson_number', 'classrooms.description', 'disciplines.description',
                 'teachers.name')
          .map do |id, weekday, number, classroom, discipline, teacher|
            { id: id, label: "#{Educora::DailySchedule::Formatter::WEEKDAY_NAMES[weekday]} · #{number}ª aula · " \
                             "#{classroom} · #{discipline} · #{teacher}" }
          end
      end
    end

    def teachers_of_unity
      @teachers_of_unity ||= begin
        year = (parse_date(params[:data]) || Educora::Config.time_zone.today).year
        holder_ids = TeacherDisciplineClassroom.joins(:classroom)
                                               .where(classrooms: { unity_id: @unity.id, year: year }, discarded_at: nil)
                                               .distinct.pluck(:teacher_id)
        substitute_ids = Educora::LessonSubstitution.kept
                                                    .where(lessons_board_lesson_weekday_id: board_lessons.map { |l| l[:id] })
                                                    .pluck(:substitute_teacher_id)
        Teacher.where(id: (holder_ids + substitute_ids).uniq).order(:name).to_a
      end
    end

    def preview_for(teacher)
      result = Educora::DailySchedule::Builder.new(teacher, @date).call
      user = User.where(teacher_id: teacher.id).to_a
      user = user.find { |u| Educora::Phone.valid?(u.phone) } || user.first
      setting = user && Educora::TeacherNotificationSetting.find_by(user_id: user.id)
      {
        teacher: teacher,
        lessons: result.lessons.select { |l| l.unity_id == @unity.id },
        removed: result.removed.select { |l| l.unity_id == @unity.id },
        other_schools: result.lessons.count { |l| l.unity_id != @unity.id },
        reason: result.reason,
        notes: result.notes,
        enabled: setting&.daily_schedule_enabled,
        phone: user && Educora::Phone.valid?(user.phone) ? Educora::Phone.mask(Educora::Phone.normalize(user.phone)) : nil
      }
    end

    def parse_date(value)
      Date.parse(value.to_s) if value.present?
    rescue ArgumentError
      nil
    end

    def back_params
      { unity_id: @unity&.id, data: params[:data].presence }
    end

    def back_with_notice(text)
      redirect_to educora_daily_schedules_path(back_params), notice: text
    end

    def back_with_alert(text)
      redirect_to educora_daily_schedules_path(back_params), alert: text
    end
  end
end
