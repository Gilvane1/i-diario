module Educora
  module DailySchedule
    # Dados FICTÍCIOS para demonstração e testes da "Minha grade de hoje".
    # Usa escolas, turmas e disciplinas já sincronizadas do i-Educar e cria professores,
    # vínculos, quadro de aulas, horários, sala, usuários e preferências marcados com o prefixo.
    class DemoData
      PERIOD_TIMES = {
        '1' => [%w[07:30 08:20], %w[08:20 09:10], %w[09:30 10:20], %w[10:20 11:10]],
        '2' => [%w[13:00 13:50], %w[13:50 14:40], %w[15:00 15:50], %w[15:50 16:40]],
        '4' => [%w[07:30 08:20], %w[08:20 09:10], %w[09:30 10:20], %w[10:20 11:10]]
      }.freeze

      attr_reader :prefix, :data

      def initialize(prefix: 'EDUCORA-DEMO', year: Date.current.year)
        @prefix = prefix
        @year = year
        @data = {}
      end

      def self.present?(prefix = 'EDUCORA-DEMO')
        Teacher.where('api_code LIKE ?', "#{prefix}-%").exists?
      end

      def create!
        unity_a, unity_b = Unity.order(:id).limit(2).to_a
        raise 'São necessárias duas escolas sincronizadas do i-Educar.' unless unity_a && unity_b

        c_morning = classroom_for(unity_b, '1')
        c_afternoon = classroom_for(unity_b, '2')
        c_other = classroom_for(unity_a, nil)
        c_extra = Classroom.where(unity_id: unity_b.id, year: @year).where.not(id: [c_morning.id, c_afternoon.id]).order(:id).first
        disciplines = Discipline.order(:id).limit(3).to_a
        raise 'São necessárias turmas e disciplinas sincronizadas do i-Educar.' if [c_morning, c_afternoon, c_other, c_extra].any?(&:nil?) || disciplines.size < 3

        ana = teacher!('ANA', 'Ana Fictícia Educora')
        bruno = teacher!('BRUNO', 'Bruno Fictício Educora')
        carla = teacher!('CARLA', 'Carla Fictícia Educora')
        davi = teacher!('DAVI', 'Davi Fictício Educora')
        elisa = teacher!('ELISA', 'Elisa Fictícia Educora')

        [unity_a, unity_b].each { |u| lesson_times!(u) }
        Educora::ClassroomRoom.find_or_initialize_by(classroom_id: c_morning.id).update!(room: 'Sala 04')

        @data = {
          unity_a: unity_a, unity_b: unity_b, c_morning: c_morning, c_afternoon: c_afternoon,
          c_other: c_other, c_extra: c_extra, ana: ana, bruno: bruno, carla: carla, davi: davi, elisa: elisa
        }

        # Ana: dois turnos na escola B e uma aula na escola A (terças).
        @data[:ana_l1] = lesson!(c_morning, ana, disciplines[0], 1, 'tuesday')
        @data[:ana_l3] = lesson!(c_morning, ana, disciplines[0], 3, 'tuesday')
        @data[:ana_pm] = lesson!(c_afternoon, ana, disciplines[1], 1, 'tuesday')
        @data[:ana_other] = lesson!(c_other, ana, disciplines[2], 2, 'tuesday')
        # Davi: tem aula, mas telefone inválido.
        @data[:davi_l2] = lesson!(c_extra, davi, disciplines[1], 2, 'tuesday')
        # Elisa: tem aula, mas NÃO ativou o aviso.
        @data[:elisa_l4] = lesson!(c_extra, elisa, disciplines[2], 4, 'tuesday')

        @data[:users] = {
          ana: user!(ana, 'ana', '(11) 98888-0001', true),
          bruno: user!(bruno, 'bruno', '(11) 98888-0002', true),
          carla: user!(carla, 'carla', '(11) 98888-0003', true),
          davi: user!(davi, 'davi', '1234', true),
          elisa: user!(elisa, 'elisa', '(11) 98888-0005', false)
        }
        @data
      end

      # Remove somente o que foi criado com o prefixo (dados de demonstração).
      def destroy!
        teachers = Teacher.where('api_code LIKE ?', "#{prefix}-%")
        teacher_ids = teachers.pluck(:id)
        return 0 if teacher_ids.empty?

        tdc_ids = TeacherDisciplineClassroom.unscoped.where(teacher_id: teacher_ids).pluck(:id)
        weekday_ids = LessonsBoardLessonWeekday.unscoped.where(teacher_discipline_classroom_id: tdc_ids).pluck(:id)
        lesson_ids = LessonsBoardLessonWeekday.unscoped.where(id: weekday_ids).pluck(:lessons_board_lesson_id)
        user_ids = User.where(teacher_id: teacher_ids).where('login LIKE ?', "#{prefix.downcase}-%").pluck(:id)

        Educora::LessonSubstitution.where(lessons_board_lesson_weekday_id: weekday_ids).delete_all
        Educora::LessonSubstitution.where(substitute_teacher_id: teacher_ids).delete_all
        Educora::WhatsappDelivery.where(teacher_id: teacher_ids).delete_all
        Educora::TeacherNotificationSetting.where(user_id: user_ids).delete_all
        LessonsBoardLessonWeekday.unscoped.where(id: weekday_ids).delete_all
        orphan_lessons = LessonsBoardLesson.unscoped.where(id: lesson_ids)
                                           .where.not(id: LessonsBoardLessonWeekday.unscoped.select(:lessons_board_lesson_id))
        board_ids = orphan_lessons.pluck(:lessons_board_id)
        orphan_lessons.delete_all
        LessonsBoard.unscoped.where(id: board_ids)
                    .where.not(id: LessonsBoardLesson.unscoped.select(:lessons_board_id)).delete_all
        User.where(id: user_ids).delete_all
        TeacherDisciplineClassroom.unscoped.where(id: tdc_ids).delete_all
        teachers.delete_all
        teacher_ids.size
      end

      private

      def classroom_for(unity, period)
        scope = Classroom.where(unity_id: unity.id, year: @year)
        scope = scope.where(period: period) if period
        scope.order(:id).first
      end

      def teacher!(code, name)
        Teacher.find_or_create_by!(api_code: "#{prefix}-#{code}") { |t| t.name = name }
      end

      def lesson_times!(unity)
        PERIOD_TIMES.each do |period, slots|
          slots.each_with_index do |(start, finish), index|
            time = Educora::LessonTime.find_or_initialize_by(unity_id: unity.id, period: period, lesson_number: index + 1)
            next if time.persisted?

            time.update!(start_time: start, end_time: finish)
          end
        end
      end

      def lesson!(classroom, teacher, discipline, number, weekday)
        tdc = TeacherDisciplineClassroom.unscoped.find_or_initialize_by(
          teacher_id: teacher.id, discipline_id: discipline.id, classroom_id: classroom.id, year: @year
        )
        tdc.assign_attributes(
          teacher_api_code: teacher.api_code, discipline_api_code: discipline.api_code.to_s,
          classroom_api_code: classroom.api_code.to_s, active: true,
          api_code: "#{teacher.api_code}-#{classroom.id}-#{discipline.id}"
        )
        tdc.save!(validate: false)

        classrooms_grade = ClassroomsGrade.unscoped.where(classroom_id: classroom.id, discarded_at: nil).order(:id).first
        board = LessonsBoard.unscoped.find_or_initialize_by(classrooms_grade_id: classrooms_grade.id,
                                                             period: classroom.period.to_s, discarded_at: nil)
        board.save!(validate: false)
        lesson = LessonsBoardLesson.unscoped.find_or_initialize_by(lessons_board_id: board.id, lesson_number: number,
                                                                   discarded_at: nil)
        lesson.save!(validate: false)
        weekday_row = LessonsBoardLessonWeekday.unscoped.find_or_initialize_by(lessons_board_lesson_id: lesson.id,
                                                                              weekday: weekday, discarded_at: nil)
        weekday_row.teacher_discipline_classroom_id = tdc.id
        weekday_row.save!(validate: false)
        weekday_row
      end

      def user!(teacher, login, phone, enabled)
        login = "#{prefix.downcase}-#{login}"
        user = User.find_or_initialize_by(login: login)
        user.assign_attributes(
          email: "#{login}@exemplo.invalid", first_name: teacher.name.split.first,
          last_name: 'Fictício(a)', teacher_id: teacher.id, phone: phone, kind: 'employee',
          status: 'active'
        )
        user.password = user.password_confirmation = "Educora#{SecureRandom.hex(6)}!" if user.new_record?
        user.save!(validate: false)
        Educora::TeacherNotificationSetting.for(user).update!(daily_schedule_enabled: enabled)
        user
      end
    end
  end
end
