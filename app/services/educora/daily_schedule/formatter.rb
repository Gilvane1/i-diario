module Educora
  module DailySchedule
    # Texto das mensagens. Só dados da grade: nada de alunos.
    module Formatter
      WEEKDAY_NAMES = {
        'sunday' => 'domingo', 'monday' => 'segunda-feira', 'tuesday' => 'terça-feira',
        'wednesday' => 'quarta-feira', 'thursday' => 'quinta-feira', 'friday' => 'sexta-feira',
        'saturday' => 'sábado'
      }.freeze
      WDAY_NAMES = %w[domingo segunda-feira terça-feira quarta-feira quinta-feira sexta-feira sábado].freeze
      FOOTER = 'Educora | Diário do Professor'.freeze

      module_function

      def daily(result, first_name:)
        lines = []
        lines << "☀️ Bom dia, prof. #{first_name}!"
        lines << "Sua grade de #{date_label(result.date)}:"
        lessons_by_unity(result.lessons).each do |unity, lessons|
          lines << ''
          lines << "🏫 #{unity}"
          lessons.each { |lesson| lines << lesson_line(lesson) }
        end
        if result.removed.any?
          lines << ''
          lines << '↪️ Hoje com professor(a) substituto(a), fora da sua grade:'
          result.removed.each { |lesson| lines << lesson_line(lesson, with_unity: true) }
        end
        lines << ''
        lines << FOOTER
        lines.join("\n")
      end

      def change(diff, date:, first_name:)
        lines = []
        lines << "🔔 Prof. #{first_name}, sua grade de #{date_label(date)} mudou:"
        if diff.added.any?
          lines << ''
          lines << '➕ Entrou na sua grade:'
          diff.added.each { |l| lines << lesson_line(l, with_unity: true) }
        end
        if diff.changed.any?
          lines << ''
          lines << '✏️ Alterada:'
          diff.changed.each do |before, after|
            lines << "#{lesson_line(before, with_unity: true)}"
            lines << "   agora: #{changed_parts(before, after)}"
          end
        end
        if diff.removed.any?
          lines << ''
          lines << '➖ Saiu da sua grade:'
          diff.removed.each do |l|
            suffix = diff.to_substitute.include?(l['weekday_id']) ? ' (passou a professor(a) substituto(a))' : ''
            lines << "#{lesson_line(l, with_unity: true)}#{suffix}"
          end
        end
        lines << ''
        lines << FOOTER
        lines.join("\n")
      end

      def date_label(date)
        "#{WDAY_NAMES[date.wday]}, #{date.strftime('%d/%m')}"
      end

      def lessons_by_unity(lessons)
        lessons.group_by { |l| value(l, 'unity') }
      end

      def lesson_line(lesson, with_unity: false)
        parts = [time_label(lesson), value(lesson, 'discipline'), value(lesson, 'classroom')]
        room = value(lesson, 'room')
        parts << room if room.present?
        parts << value(lesson, 'unity') if with_unity
        line = parts.join(' · ')
        line += ' (substituição)' if value(lesson, 'substitution')
        line
      end

      def time_label(lesson)
        start = value(lesson, 'start_time')
        finish = value(lesson, 'end_time')
        return "#{value(lesson, 'lesson_number')}ª aula (horário não cadastrado)" if start.blank?

        "#{hm(start)}–#{hm(finish)}"
      end

      def changed_parts(before, after)
        parts = []
        parts << "horário #{time_label(after)}" if time_label(before) != time_label(after)
        parts << "sala #{value(after, 'room') || 'não informada'}" if value(before, 'room') != value(after, 'room')
        parts << "turma #{value(after, 'classroom')}" if value(before, 'classroom') != value(after, 'classroom')
        parts << "disciplina #{value(after, 'discipline')}" if value(before, 'discipline') != value(after, 'discipline')
        parts.join(', ')
      end

      def hm(value)
        value.to_s.sub(':', 'h')
      end

      def value(lesson, field)
        lesson.respond_to?(field) ? lesson.public_send(field) : lesson[field]
      end
    end
  end
end
