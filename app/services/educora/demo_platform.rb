module Educora
  # Preenche o i-Diário com dados de TESTE (fictícios) para a rede da planilha "dados-teste-educora":
  # papel "Professor(a)", usuários dos professores sincronizados do i-Educar, grade (quadro de aulas),
  # chamadas, conteúdos, avaliação com notas. Usa os modelos e validações do i-Diário.
  # Idempotente: rodar de novo não duplica. Nunca roda em produção.
  class DemoPlatform
    TEACHERS = {
      'Juliana Castro Fictícia' => 'juliana.ficticia',
      'Ricardo Alves Fictício' => 'ricardo.ficticio',
      'Fernanda Nunes Fictícia' => 'fernanda.ficticia',
      'Paulo Mendes Fictício' => 'paulo.ficticio'
    }.freeze
    CONTENTS = [
      'Leitura compartilhada e interpretação de texto',
      'Sistema de numeração decimal',
      'Seres vivos e ambiente',
      'Produção de texto: relato pessoal',
      'Frações no cotidiano'
    ].freeze

    attr_reader :log

    def initialize(password:, days: 10)
      raise 'Dados de teste não são gerados em produção.' if Rails.env.production?

      @password = password
      @days = days
      @log = []
      @year = Date.current.year
    end

    def run!
      role = teacher_role!
      users = TEACHERS.map { |name, login| user!(name, login, role) }.compact
      @log << "Usuários de professor: #{users.map(&:login).join(', ')} (papel #{role.name})."
      test_setting!
      users.each do |user|
        tdcs = TeacherDisciplineClassroom.where(teacher_id: user.teacher_id, year: @year, active: true).includes(:classroom, :discipline).to_a
        next if tdcs.empty?

        board!(tdcs)
        frequencies!(user, tdcs)
        contents!(user, tdcs)
        avaliation!(user, tdcs)
      end
      @log
    end

    private

    def admin
      @admin ||= User.where(admin: true).order(:id).first || User.order(:id).first
    end

    # Papel com todas as funcionalidades que o próprio i-Diário permite ao nível "professor".
    def teacher_role!
      role = Role.find_or_initialize_by(name: 'Professor(a)', access_level: AccessLevel::TEACHER)
      return role if role.persisted?

      role.author = admin
      valid = Features.list.map(&:to_s)
      FeaturesAccessLevels.teacher_features.map(&:to_s).select { |f| valid.include?(f) }.each do |feature|
        role.permissions.build(feature: feature.to_s, permission: Permissions::CHANGE)
      end
      role.save!
      role
    end

    def user!(name, login, role)
      teacher = Teacher.where(name: name).order(:id).first
      unless teacher
        @log << "Professor(a) #{name} ainda não sincronizado(a) do i-Educar: pulado."
        return
      end
      user = User.find_or_initialize_by(login: login)
      user.assign_attributes(email: "#{login}@exemplo.invalid", first_name: name.split.first, last_name: name.split[1..-1].join(' '),
                             teacher_id: teacher.id, kind: 'employee', status: 'active')
      user.password = user.password_confirmation = @password if user.new_record?
      user.save!(validate: false)
      unities = TeacherDisciplineClassroom.where(teacher_id: teacher.id, year: @year).joins(:classroom).distinct.pluck('classrooms.unity_id')
      unities.each { |unity_id| UserRole.find_or_create_by!(user_id: user.id, role_id: role.id, unity_id: unity_id) }
      # Perfil já escolhido (escola, turma, disciplina e ano) para a demonstração abrir direto no trabalho.
      tdc = TeacherDisciplineClassroom.where(teacher_id: teacher.id, year: @year, active: true).includes(:classroom).order(:id).first
      if tdc && user.current_knowledge_area_id.blank?
        user_role = UserRole.find_by(user_id: user.id, role_id: role.id, unity_id: tdc.classroom.unity_id)
        user.update_columns(current_user_role_id: user_role.id, current_unity_id: tdc.classroom.unity_id, current_classroom_id: tdc.classroom_id,
                            current_discipline_id: tdc.discipline_id, current_school_year: @year,
                            current_knowledge_area_id: tdc.discipline.knowledge_area_id)
      end
      user
    end

    def test_setting!
      @test_setting = TestSetting.find_by(year: @year)
      return if @test_setting

      @test_setting = TestSetting.new(year: @year, exam_setting_type: ExamSettingTypes::GENERAL, average_calculation_type: AverageCalculationTypes::ARITHMETIC,
                                      minimum_score: 0, maximum_score: 10, number_of_decimal_places: 1)
      @test_setting.save!
      @log << "Configuração de avaliação #{@year} criada (nota 0 a 10, média aritmética)."
    end

    # Quadro de aulas: as disciplinas do professor distribuídas nas aulas 1 a 4, de segunda a sexta.
    def board!(tdcs)
      weekdays = %w[monday tuesday wednesday thursday friday]
      tdcs.group_by(&:classroom).each do |classroom, list|
        grade = ClassroomsGrade.unscoped.where(classroom_id: classroom.id, discarded_at: nil).order(:id).first
        next unless grade

        board = LessonsBoard.unscoped.find_or_create_by!(classrooms_grade_id: grade.id, period: classroom.period.to_s, discarded_at: nil)
        slot = 0
        weekdays.each do |weekday|
          (1..4).each do |number|
            tdc = list[slot % list.size]
            slot += 1
            lesson = LessonsBoardLesson.unscoped.find_or_create_by!(lessons_board_id: board.id, lesson_number: number, discarded_at: nil)
            day = LessonsBoardLessonWeekday.unscoped.find_or_initialize_by(lessons_board_lesson_id: lesson.id, weekday: weekday, discarded_at: nil)
            next if day.persisted?

            day.teacher_discipline_classroom_id = tdc.id
            day.save!(validate: false)
          end
        end
      end
    end

    def school_days(classroom)
      calendar = SchoolCalendar.find_by(unity_id: classroom.unity_id, year: @year)
      return [nil, []] unless calendar

      days = []
      date = Date.current - 1
      while days.size < @days && date > Date.current - 60
        days << date if calendar.school_day?(date)
        date -= 1
      end
      [calendar, days.reverse]
    end

    # Chamadas dos últimos dias letivos; faltas fictícias em padrão fixo (sempre as mesmas ao repetir).
    def frequencies!(user, tdcs)
      created = 0
      tdcs.group_by(&:classroom).each do |classroom, list|
        calendar, days = school_days(classroom)
        next unless calendar

        by_discipline = classroom.first_exam_rule&.frequency_type == FrequencyTypes::BY_DISCIPLINE
        days.each_with_index do |date, d|
          targets = by_discipline ? list.first(2).map(&:discipline_id) : [nil]
          targets.each do |discipline_id|
            params = { unity_id: classroom.unity_id, classroom_id: classroom.id, frequency_date: date, period: classroom.period,
                       discipline_id: discipline_id, school_calendar: calendar, owner_teacher_id: user.teacher_id, origin: 'web' }
            params[:class_numbers] = [1] if by_discipline
            next if DailyFrequency.where(classroom_id: classroom.id, frequency_date: date, discipline_id: discipline_id).exists?

            DailyFrequenciesCreator.find_or_create!(params).compact.each do |frequency|
              frequency.students.order(:id).each_with_index do |fs, i|
                fs.update_column(:present, ((i + d) % 9) != 0)
              end
              created += 1
            end
          end
        end
      end
      @log << "#{user.login}: #{created} chamada(s) lançada(s)." if created.positive?
    end

    def contents!(user, tdcs)
      created = 0
      tdcs.group_by(&:classroom).each do |classroom, list|
        _calendar, days = school_days(classroom)
        days.last(5).each_with_index do |date, i|
          tdc = list[i % list.size]
          next if DisciplineContentRecord.joins(:content_record)
                                         .where(discipline_id: tdc.discipline_id, content_records: { classroom_id: classroom.id, record_date: date }).exists?

          content = Content.find_or_create_by!(description: CONTENTS[i % CONTENTS.size])
          record = DisciplineContentRecord.new(discipline_id: tdc.discipline_id, class_number: 1)
          record.build_content_record(classroom_id: classroom.id, teacher_id: user.teacher_id, record_date: date, origin: 'web',
                                      unity_id: classroom.unity_id, daily_activities_record: 'Atividade em grupo e correção coletiva.')
          record.content_record.content_ids = [content.id]
          record.content_record.teacher = user.teacher
          record.content_record.current_user = user if record.content_record.respond_to?(:current_user=)
          record.teacher_id = user.teacher_id if record.respond_to?(:teacher_id=)
          if record.save
            created += 1
          else
            @log << "Conteúdo não lançado (#{classroom.description}, #{date}): #{record.errors.full_messages.to_sentence}"
          end
        end
      end
      @log << "#{user.login}: #{created} registro(s) de conteúdo." if created.positive?
    end

    # Uma avaliação por turma (primeira disciplina) com notas fictícias de 5,0 a 10,0.
    def avaliation!(user, tdcs)
      tdcs.group_by(&:classroom).each do |classroom, list|
        tdc = list.find { |t| t.score_type.blank? || t.score_type.to_s == ScoreTypes::NUMERIC.to_s } # nota numérica
        next unless tdc

        calendar, days = school_days(classroom)
        next unless calendar && days.any?
        next if Avaliation.where(classroom_id: classroom.id, discipline_id: tdc.discipline_id, description: 'Avaliação diagnóstica (teste)').exists?

        grade_ids = classroom.classrooms_grades.pluck(:grade_id)
        @test_setting.update_column(:grades, (@test_setting.grades.to_a + grade_ids.map(&:to_s)).uniq) if @test_setting.respond_to?(:grades)
        avaliation = Avaliation.new(classroom: classroom, discipline_id: tdc.discipline_id, school_calendar: calendar, test_setting: @test_setting,
                                    test_date: days.last, description: 'Avaliação diagnóstica (teste)', weight: 10, grade_ids: grade_ids)
        avaliation.teacher_id = user.teacher_id
        unless avaliation.save
          @log << "Avaliação não criada (#{classroom.description}): #{avaliation.errors.full_messages.to_sentence}"
          next
        end
        note = DailyNote.create!(avaliation: avaliation)
        StudentEnrollment.by_classroom(classroom).active.includes(:student).each_with_index do |enrollment, i|
          DailyNoteStudent.create!(daily_note: note, student_id: enrollment.student_id, note: [5.0, 6.5, 7.0, 8.0, 8.5, 9.5, 10.0][i % 7])
        end
        @log << "#{user.login}: avaliação com notas em #{classroom.description}."
      end
    end
  end
end
