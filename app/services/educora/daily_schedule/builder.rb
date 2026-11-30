module Educora
  module DailySchedule
    # Monta a grade de um professor em uma data, a partir do Quadro de aulas do i-Diário.
    # É a MESMA lógica usada pela simulação, pela prévia da direção e pelo envio agendado.
    class Builder
      WEEKDAY_BY_WDAY = { 1 => 'monday', 2 => 'tuesday', 3 => 'wednesday', 4 => 'thursday', 5 => 'friday' }.freeze

      Lesson = Struct.new(:weekday_id, :lesson_number, :start_time, :end_time, :discipline, :classroom,
                          :classroom_id, :unity_id, :unity, :room, :substitution, keyword_init: true) do
        def key
          weekday_id.to_s
        end

        def sort_key
          [start_time || '99:99', unity.to_s, lesson_number.to_i]
        end

        def to_h
          {
            'weekday_id' => weekday_id, 'lesson_number' => lesson_number, 'start_time' => start_time,
            'end_time' => end_time, 'discipline' => discipline, 'classroom' => classroom,
            'classroom_id' => classroom_id, 'unity_id' => unity_id, 'unity' => unity, 'room' => room,
            'substitution' => substitution
          }
        end
      end

      Result = Struct.new(:teacher, :date, :lessons, :removed, :reason, :notes, keyword_init: true) do
        def empty?
          lessons.empty?
        end

        def snapshot
          {
            'date' => date.iso8601,
            'lessons' => lessons.map(&:to_h),
            'removed' => removed.map(&:to_h)
          }
        end
      end

      def initialize(teacher, date)
        @teacher = teacher
        @date = date.to_date
      end

      def call
        rows = fetch_rows
        if rows.empty?
          return result([], [], 'professor sem aulas no Quadro de aulas deste ano letivo')
        end

        own = rows.select { |r| r['holder_id'].to_i == @teacher.id }
        substitutions = active_substitutions(rows.map { |r| r['weekday_id'].to_i })

        lessons = []
        removed = []
        notes = []
        reasons = []

        rows.group_by { |r| r['unity_id'].to_i }.each do |unity_id, unity_rows|
          weekday, day_reason = effective_weekday(unity_id, unity_rows.first['unity'])
          if weekday.nil?
            reasons << day_reason
            next
          end

          unity_rows.select { |r| r['weekday'] == weekday }.each do |row|
            substitution = substitutions[row['weekday_id'].to_i]
            mine_as_holder = row['holder_id'].to_i == @teacher.id
            mine_as_substitute = substitution && substitution.substitute_teacher_id == @teacher.id

            next unless mine_as_holder || mine_as_substitute

            school_day, school_reason = school_day?(row)
            unless school_day
              reasons << school_reason
              next
            end

            lesson = build_lesson(row, mine_as_substitute ? true : false)
            if mine_as_holder && substitution && !mine_as_substitute
              removed << lesson
            else
              lessons << lesson
            end
          end
        end

        lessons.sort_by!(&:sort_key)
        removed.sort_by!(&:sort_key)
        notes << 'Há aulas sem horário cadastrado em "Horário das aulas".' if lessons.any? { |l| l.start_time.nil? }

        reason = nil
        if lessons.empty?
          reason = prioritized(reasons) ||
                   "professor sem aula nesta data (nenhuma aula de #{weekday_label(WEEKDAY_BY_WDAY[@date.wday])} no Quadro de aulas)"
          reason = 'professor sem aula nesta data (as aulas deste dia estão com substituto)' if removed.any? && reasons.empty?
        end

        _ = own
        result(lessons, removed, reason, notes)
      end

      private

      # O motivo que pede uma ação da escola vem antes dos motivos informativos.
      def prioritized(reasons)
        list = reasons.compact.uniq
        list.find { |r| r.include?('sem grade definida') } ||
          list.find { |r| r.include?('não cadastrado') } ||
          list.find { |r| r.start_with?('dia não letivo:') } ||
          list.first
      end

      def result(lessons, removed, reason, notes = [])
        Result.new(teacher: @teacher, date: @date, lessons: lessons, removed: removed, reason: reason, notes: notes)
      end

      # Todas as aulas do ano em que o professor é titular ou substituto com período ativo na data.
      def fetch_rows
        substitute_ids = Educora::LessonSubstitution.active_on(@date)
                                                    .where(substitute_teacher_id: @teacher.id)
                                                    .pluck(:lessons_board_lesson_weekday_id)
        conn = ActiveRecord::Base.connection
        ids_sql = substitute_ids.any? ? substitute_ids.map { |i| Integer(i) }.join(',') : 'NULL'
        sql = <<-SQL
          SELECT w.id AS weekday_id, w.weekday, l.lesson_number, b.period AS board_period,
                 c.id AS classroom_id, c.description AS classroom, c.period AS classroom_period,
                 c.unity_id, u.name AS unity, cg.grade_id, tdc.teacher_id AS holder_id,
                 tdc.discipline_id, d.description AS discipline, r.room
            FROM lessons_board_lesson_weekdays w
            JOIN lessons_board_lessons l ON l.id = w.lessons_board_lesson_id AND l.discarded_at IS NULL
            JOIN lessons_boards b ON b.id = l.lessons_board_id AND b.discarded_at IS NULL
            JOIN classrooms_grades cg ON cg.id = b.classrooms_grade_id AND cg.discarded_at IS NULL
            JOIN classrooms c ON c.id = cg.classroom_id AND c.discarded_at IS NULL
            JOIN unities u ON u.id = c.unity_id
            JOIN teacher_discipline_classrooms tdc ON tdc.id = w.teacher_discipline_classroom_id
                 AND tdc.discarded_at IS NULL AND COALESCE(tdc.active, TRUE)
            JOIN disciplines d ON d.id = tdc.discipline_id
            LEFT JOIN educora_classroom_rooms r ON r.classroom_id = c.id
           WHERE w.discarded_at IS NULL
             AND c.year = #{conn.quote(@date.year)}
             AND (tdc.teacher_id = #{conn.quote(@teacher.id)} OR w.id IN (#{ids_sql}))
        SQL
        conn.select_all(sql).to_a
      end

      def active_substitutions(weekday_ids)
        return {} if weekday_ids.empty?

        Educora::LessonSubstitution.active_on(@date)
                                   .where(lessons_board_lesson_weekday_id: weekday_ids)
                                   .order(:created_at)
                                   .index_by(&:lessons_board_lesson_weekday_id)
      end

      # Qual dia do Quadro de aulas vale nesta data para a escola.
      def effective_weekday(unity_id, unity_name)
        extra = Educora::SchoolDaySchedule.find_by(unity_id: unity_id, date: @date)
        return [extra.follows_weekday, nil] if extra

        weekday = WEEKDAY_BY_WDAY[@date.wday]
        return [weekday, nil] if weekday

        calendar = calendar_for(unity_id)
        if calendar && calendar.school_day?(@date)
          return [nil, "dia letivo extra em #{unity_name} sem grade definida: informe em " \
                       '"Grade do dia > Dias letivos extras" qual dia da semana ele segue']
        end

        [nil, 'dia não letivo (fim de semana)']
      end

      def school_day?(row)
        calendar = calendar_for(row['unity_id'].to_i)
        return [false, "calendário letivo #{@date.year} não cadastrado para #{row['unity']}"] unless calendar

        @school_day_cache ||= {}
        cache_key = [row['unity_id'], row['grade_id'], row['classroom_id'], row['discipline_id']]
        @school_day_cache[cache_key] ||= calendar.school_day?(
          @date, row['grade_id'].presence&.to_i, row['classroom_id'].to_i, row['discipline_id'].to_i
        )
        return [true, nil] if @school_day_cache[cache_key]

        [false, "dia não letivo#{non_school_description(calendar)}"]
      end

      def non_school_description(calendar)
        event = calendar.events
                        .where(event_type: [EventTypes::NO_SCHOOL, EventTypes::NO_SCHOOL_WITH_FREQUENCY])
                        .where('start_date <= ? AND end_date >= ?', @date, @date)
                        .first
        event ? ": #{event.description}" : ' no calendário da escola'
      rescue StandardError
        ' no calendário da escola'
      end

      def calendar_for(unity_id)
        @calendars ||= {}
        return @calendars[unity_id] if @calendars.key?(unity_id)

        @calendars[unity_id] = SchoolCalendar.by_unity_id(unity_id).by_year(@date.year).first
      end

      def build_lesson(row, substitution)
        period = row['board_period'].presence || row['classroom_period']
        times = lesson_times(row['unity_id'].to_i, period)[row['lesson_number'].to_i]
        Lesson.new(
          weekday_id: row['weekday_id'].to_i,
          lesson_number: row['lesson_number'].to_i,
          start_time: times&.start_time&.strftime('%H:%M'),
          end_time: times&.end_time&.strftime('%H:%M'),
          discipline: row['discipline'].to_s.strip,
          classroom: row['classroom'].to_s.strip,
          classroom_id: row['classroom_id'].to_i,
          unity_id: row['unity_id'].to_i,
          unity: row['unity'].to_s.strip,
          room: row['room'].presence,
          substitution: substitution
        )
      end

      def lesson_times(unity_id, period)
        @times ||= {}
        @times[[unity_id, period.to_s]] ||= Educora::LessonTime.lookup(unity_id, period)
      end

      def weekday_label(weekday)
        Formatter::WEEKDAY_NAMES[weekday] || weekday.to_s
      end
    end
  end
end
