module Educora
  module DailySchedule
    # Cenários de aceitação da "Minha grade de hoje".
    # Tudo roda dentro de uma transação que é DESFEITA no final: nenhum dado fica gravado,
    # e a W-API é substituída por um cliente falso (nenhuma mensagem sai).
    class Scenarios
      FakeClient = Struct.new(:responses, :calls) do
        def send_text(phone, message)
          calls << { phone: phone, message: message }
          responses.shift || WApiClient::Result.new(status: 'accepted', message_id: "fake-#{calls.size}")
        end
      end

      TUESDAY = Date.new(2026, 12, 1)
      HOLIDAY = Date.new(2026, 12, 8)
      SATURDAY = Date.new(2026, 12, 5)
      NETWORK = 'rede-cenarios'.freeze

      def initialize(out: $stdout)
        @out = out
        @results = []
      end

      def run
        ActiveRecord::Base.transaction do
          @d = DemoData.new(prefix: 'EDUCORA-CENARIO', year: 2026).create!
          prepare_calendar
          run_all
          raise ActiveRecord::Rollback
        end
        report
      end

      private

      def run_all
        builder_scenarios
        dispatch_scenarios
        change_scenarios
        api_scenarios
        scheduler_scenario
      end

      # ---------- montagem da grade ----------
      def builder_scenarios
        ana = Builder.new(@d[:ana], TUESDAY).call
        check('Dia normal: aulas ordenadas por horário', ana.lessons.map(&:start_time) == ana.lessons.map(&:start_time).sort)
        check('Duas escolas na mesma mensagem', ana.lessons.map(&:unity_id).uniq.size == 2)
        check('Dois turnos (manhã e tarde) na mesma mensagem',
              ana.lessons.any? { |l| l.start_time.to_s < '12:00' } && ana.lessons.any? { |l| l.start_time.to_s >= '13:00' })
        check('Sala aparece quando cadastrada', ana.lessons.any? { |l| l.room == 'Sala 04' })

        Educora::LessonSubstitution.create!(lessons_board_lesson_weekday_id: @d[:ana_l3].id,
                                            substitute_teacher_id: @d[:bruno].id,
                                            start_date: TUESDAY, end_date: TUESDAY, reason: 'Cenário')
        ana = Builder.new(@d[:ana], TUESDAY).call
        bruno = Builder.new(@d[:bruno], TUESDAY).call
        check('Substituição antes das 6h: aula sai da grade da titular', ana.removed.size == 1 &&
              ana.lessons.none? { |l| l.weekday_id == @d[:ana_l3].id })
        check('Substituição antes das 6h: aula aparece na grade do substituto',
              bruno.lessons.size == 1 && bruno.lessons.first.substitution)
        message = Formatter.daily(ana, first_name: 'Ana')
        check('Mensagem da titular avisa a aula com substituto', message.include?('substituto'))
        check('Mensagem não contém nomes de alunos (só grade)', !message.match?(/aluno/i))

        carla = Builder.new(@d[:carla], TUESDAY).call
        check('Professor sem aula: grade vazia com motivo', carla.empty? && carla.reason.to_s.include?('sem aula'))

        holiday = Builder.new(@d[:ana], HOLIDAY).call
        check('Feriado: grade vazia com motivo "dia não letivo"', holiday.empty? && holiday.reason.to_s.include?('não letivo'))

        saturday_without_rule = Builder.new(@d[:ana], SATURDAY).call
        check('Sábado letivo sem regra: pede para informar o dia que ele segue',
              saturday_without_rule.empty? && saturday_without_rule.reason.to_s.include?('sem grade definida'))
        Educora::SchoolDaySchedule.create!(unity_id: @d[:unity_b].id, date: SATURDAY, follows_weekday: 'tuesday')
        saturday = Builder.new(@d[:ana], SATURDAY).call
        check('Sábado letivo seguindo terça: aulas só da escola com sábado letivo',
              saturday.lessons.any? && saturday.lessons.all? { |l| l.unity_id == @d[:unity_b].id })
        sunday = Builder.new(@d[:ana], SATURDAY + 1).call
        check('Domingo: dia não letivo', sunday.empty? && sunday.reason.to_s.include?('não letivo'))
      end

      # ---------- envio diário ----------
      def dispatch_scenarios
        client = FakeClient.new([], [])
        dispatcher = Dispatcher.new(gateway: WhatsappGateway.new(client: client, mode: 'simulation'), network_key: NETWORK)
        outcomes = dispatcher.run_daily(TUESDAY).index_by(&:teacher_id)
        check('Simulação: monta a prévia e não chama a W-API', client.calls.empty? &&
              outcomes[@d[:ana].id]&.status == 'simulated')
        check('Professor sem aula não recebe mensagem', outcomes[@d[:carla].id]&.status == 'no_lessons')
        check('Telefone inválido: não envia e registra o motivo', outcomes[@d[:davi].id]&.status == 'skipped')
        check('Aviso desativado: professor fica fora do envio', !outcomes.key?(@d[:elisa].id))

        delivery = Educora::WhatsappDelivery.find(outcomes[@d[:ana].id].delivery_id)
        check('Registro não guarda o telefone completo', !delivery.masked_destination.to_s.include?('988880001'))

        again = dispatcher.run_daily(TUESDAY).index_by(&:teacher_id)
        count = Educora::WhatsappDelivery.where(network_key: NETWORK, teacher_id: @d[:ana].id,
                                                purpose: 'daily_schedule').count
        check('Execução duplicada do agendador: um único registro por professor e data',
              again[@d[:ana].id]&.status == 'already_registered' && count == 1)

        gateway = WhatsappGateway.new(client: client, mode: 'simulation')
        key = WhatsappGateway.unique_key('rede-cenarios-concorrencia', 'daily', @d[:ana].id)
        args = { unique_key: key, purpose: 'daily_schedule', network_key: 'rede-cenarios-concorrencia',
                 reference_date: TUESDAY, teacher_id: nil, user_id: nil, phone: '11988880001',
                 message: 'x', snapshot: {} }
        first = gateway.register(**args)
        second = gateway.register(**args)
        claim_a = gateway.deliver(first.id, '11988880001')
        claim_b = gateway.deliver(first.id, '11988880001')
        check('Duas execuções simultâneas: banco aceita um registro e só uma execução processa',
              first && second.nil? && claim_a && claim_b.nil?)

        test_client = FakeClient.new([], [])
        test_dispatcher = Dispatcher.new(
          gateway: WhatsappGateway.new(client: test_client, mode: 'test', test_phone: '(21) 97777-0000'),
          network_key: NETWORK
        )
        test_dispatcher.run_daily(TUESDAY, only_teacher_id: @d[:ana].id)
        check('Teste controlado: envia só para o número de teste',
              test_client.calls.size == 1 && test_client.calls.first[:phone] == '5521977770000')
      end

      # ---------- alterações depois das 6h ----------
      def change_scenarios
        client = FakeClient.new([], [])
        dispatcher = Dispatcher.new(gateway: WhatsappGateway.new(client: client, mode: 'simulation'), network_key: NETWORK)

        check('Sem mudança: nenhum aviso de alteração', dispatcher.run_changes(TUESDAY).empty?)

        Educora::ClassroomRoom.find_by(classroom_id: @d[:c_morning].id).update!(room: 'Sala 08')
        outcomes = dispatcher.run_changes(TUESDAY)
        affected = outcomes.map(&:teacher_id).sort
        expected = [@d[:ana].id, @d[:bruno].id].sort
        change = Educora::WhatsappDelivery.where(network_key: NETWORK, purpose: 'schedule_change',
                                                 teacher_id: @d[:ana].id).last
        check('Troca de sala após 6h: avisa somente os professores afetados', affected == expected)
        check('Aviso de alteração informa a nova sala', change&.message.to_s.include?('Sala 08'))
        check('Repetir a verificação não duplica o aviso de alteração', dispatcher.run_changes(TUESDAY).empty?)

        Educora::LessonSubstitution.create!(lessons_board_lesson_weekday_id: @d[:ana_pm].id,
                                            substitute_teacher_id: @d[:carla].id,
                                            start_date: TUESDAY, end_date: TUESDAY, reason: 'Cenário tarde')
        outcomes = dispatcher.run_changes(TUESDAY).index_by(&:teacher_id)
        ana_msg = Educora::WhatsappDelivery.where(network_key: NETWORK, purpose: 'schedule_change',
                                                  teacher_id: @d[:ana].id).order(:id).last&.message.to_s
        carla_msg = Educora::WhatsappDelivery.where(network_key: NETWORK, purpose: 'schedule_change',
                                                    teacher_id: @d[:carla].id).order(:id).last&.message.to_s
        check('Substituição após 6h: titular é avisada de que a aula saiu da grade',
              outcomes.key?(@d[:ana].id) && ana_msg.include?('Saiu da sua grade'))
        check('Substituição após 6h: substituta (sem aula às 6h) é avisada da nova aula',
              outcomes.key?(@d[:carla].id) && carla_msg.include?('Entrou na sua grade'))
      end

      # ---------- W-API ----------
      def api_scenarios
        failing = FakeClient.new([WApiClient::Result.new(status: 'failed', error: 'W-API respondeu HTTP 503')], [])
        gateway = WhatsappGateway.new(client: failing, mode: 'production')
        delivery = gateway.register(unique_key: 'cenario-falha', purpose: 'daily_schedule', network_key: NETWORK,
                                    reference_date: TUESDAY, teacher_id: @d[:ana].id, user_id: nil,
                                    phone: '11988880001', message: 'teste', snapshot: {})
        result = gateway.deliver(delivery.id, '11988880001')
        check('Falha da W-API: registra "Falhou" com o motivo', result.status == 'failed' && result.error.include?('503'))
        check('Falha da W-API: pode ser reenviada', gateway.requeue(result.reload))

        timeout = FakeClient.new([WApiClient::Result.new(status: 'uncertain', error: 'Tempo esgotado')], [])
        gateway = WhatsappGateway.new(client: timeout, mode: 'production')
        delivery = gateway.register(unique_key: 'cenario-timeout', purpose: 'daily_schedule', network_key: NETWORK,
                                    reference_date: TUESDAY, teacher_id: @d[:ana].id, user_id: nil,
                                    phone: '11988880001', message: 'teste', snapshot: {})
        result = gateway.deliver(delivery.id, '11988880001')
        check('Timeout: resultado "incerto", sem reenvio automático',
              result.status == 'uncertain' && !gateway.requeue(result.reload))
        check('Timeout: reenvio só com confirmação explícita', gateway.requeue(result.reload, confirm_uncertain: true))

        ok = FakeClient.new([WApiClient::Result.new(status: 'accepted', message_id: 'ABC123')], [])
        gateway = WhatsappGateway.new(client: ok, mode: 'production')
        delivery = gateway.register(unique_key: 'cenario-ok', purpose: 'daily_schedule', network_key: NETWORK,
                                    reference_date: TUESDAY, teacher_id: @d[:ana].id, user_id: nil,
                                    phone: '11988880001', message: 'teste', snapshot: {})
        result = gateway.deliver(delivery.id, '11988880001')
        check('Aceita pela API: guarda o identificador e não marca como entregue',
              result.status == 'accepted' && result.provider_message_id == 'ABC123' && result.delivered_at.nil?)
      end

      def scheduler_scenario
        entity = Entity.current || Entity.active.first
        lock = "educora:grade:tick:#{entity.id}"
        Scheduler.acquire(lock, 30)
        outcome = Scheduler.run_for(entity, Time.current.in_time_zone(Config.time_zone).change(hour: 6, min: 1))
        Scheduler.release(lock)
        check('Agendador em paralelo: segunda execução é barrada pela trava', outcome == :locked)
      end

      # Feriado em 08/12 nas duas escolas; sábado 05/12 letivo só na escola B.
      def prepare_calendar
        [@d[:unity_a], @d[:unity_b]].each do |unity|
          calendar = SchoolCalendar.by_unity_id(unity.id).by_year(2026).first
          next unless calendar

          event!(calendar, HOLIDAY, EventTypes::NO_SCHOOL, 'Feriado fictício (cenário)')
          event!(calendar, SATURDAY, EventTypes::EXTRA_SCHOOL, 'Sábado letivo fictício (cenário)') if unity == @d[:unity_b]
        end
      end

      def event!(calendar, date, type, description)
        event = SchoolCalendarEvent.new(school_calendar_id: calendar.id, description: description,
                                        start_date: date, end_date: date, event_type: type,
                                        coverage: EventCoverageType::BY_UNITY,
                                        periods: Periods.list, legend: 'C')
        event.save!(validate: false)
      end

      def check(name, ok)
        @results << [name, ok ? true : false]
      end

      def report
        @out.puts
        @out.puts 'CENÁRIOS — Minha grade de hoje (dados fictícios, transação desfeita)'
        @out.puts '-' * 72
        @results.each { |name, ok| @out.puts "#{ok ? '[OK]   ' : '[FALHA]'} #{name}" }
        @out.puts '-' * 72
        passed = @results.count(&:last)
        @out.puts "#{passed} de #{@results.size} cenários aprovados"
        passed == @results.size
      end
    end
  end
end
