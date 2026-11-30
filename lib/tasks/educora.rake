# Educora — "Minha grade de hoje" (WhatsApp às 6h).
# Todas as tarefas aceitam ENTIDADE=<domínio> (padrão: a primeira rede ativa, "localhost" no teste).
namespace :educora do
  namespace :grade do
    def educora_entity
      domain = ENV['ENTIDADE'].presence
      entity = domain ? Entity.find_by(domain: domain) : Entity.active.order(:id).first
      abort "Rede (entidade) não encontrada: #{domain || '(nenhuma ativa)'}" unless entity
      entity
    end

    def educora_date
      value = ENV['DATA'].presence
      return Educora::Config.time_zone.today unless value

      Date.strptime(value, value.include?('/') ? '%d/%m/%Y' : '%Y-%m-%d')
    rescue ArgumentError
      abort "Data inválida: #{value}. Use DATA=AAAA-MM-DD ou DATA=DD/MM/AAAA"
    end

    def educora_find_teacher(value)
      abort 'Informe o professor: PROFESSOR=<id ou parte do nome>' if value.blank?
      return Teacher.find_by(id: value.to_i) if value =~ /\A\d+\z/

      found = Teacher.where('unaccent(name) ILIKE unaccent(?)', "%#{value}%").order(:name).limit(10).to_a
      abort "Nenhum professor encontrado com \"#{value}\"" if found.empty?
      if found.size > 1
        puts "Mais de um professor encontrado com \"#{value}\". Use o número (id):"
        found.each { |t| puts "  #{t.id.to_s.rjust(6)}  #{t.name}" }
        abort
      end
      found.first
    rescue ActiveRecord::StatementInvalid
      Teacher.where('name ILIKE ?', "%#{value}%").order(:name).first
    end

    desc 'Mostra a mensagem que seria enviada. Ex.: rake educora:grade:simular DATA=2026-12-01 PROFESSOR=Ana'
    task simular: :environment do
      date = educora_date
      educora_entity.using_connection do
        teacher = educora_find_teacher(ENV['PROFESSOR'])
        abort 'Professor não encontrado.' unless teacher

        dispatcher = Educora::DailySchedule::Dispatcher.new
        result, message = dispatcher.preview(teacher, date)
        users = User.where(teacher_id: teacher.id).to_a
        user = users.find { |u| Educora::Phone.valid?(u.phone) } || users.first
        setting = user && Educora::TeacherNotificationSetting.find_by(user_id: user.id)

        puts
        puts "Professor(a): #{teacher.name} (id #{teacher.id})"
        puts "Data simulada: #{Educora::DailySchedule::Formatter.date_label(date)} (#{date.strftime('%d/%m/%Y')})"
        puts "Usuário vinculado: #{user ? user.login : 'nenhum'}"
        puts "Telefone: #{user && Educora::Phone.valid?(user.phone) ? Educora::Phone.mask(Educora::Phone.normalize(user.phone)) : 'ausente ou inválido'}"
        puts "Aviso ativado pelo professor: #{setting&.daily_schedule_enabled ? 'sim' : 'não'}"
        puts "Modo atual: #{Educora::WhatsappDelivery::MODES[Educora::Config.whatsapp_mode]}"
        puts '-' * 60
        if message
          puts message
        else
          puts "GRADE VAZIA — motivo: #{result.reason}"
        end
        puts '-' * 60
        result.notes.each { |n| puts "Observação: #{n}" }
        puts 'Nada foi enviado nem gravado (simulação).'
      end
    end

    desc 'Lista professores com aulas no Quadro de aulas (para escolher o PROFESSOR=)'
    task professores: :environment do
      educora_entity.using_connection do
        ids = LessonsBoardLessonWeekday.joins(:teacher_discipline_classroom)
                                       .distinct.pluck('teacher_discipline_classrooms.teacher_id')
        Teacher.where(id: ids).order(:name).each do |teacher|
          user = User.where(teacher_id: teacher.id).first
          enabled = user && Educora::TeacherNotificationSetting.find_by(user_id: user.id)&.daily_schedule_enabled
          puts "#{teacher.id.to_s.rjust(6)}  #{teacher.name.ljust(40)} aviso: #{enabled ? 'ativado' : 'desativado'}"
        end
      end
    end

    desc 'Executa o envio do dia agora (no modo configurado). Ex.: rake educora:grade:enviar DATA=2026-12-01 [PROFESSOR=id]'
    task enviar: :environment do
      date = educora_date
      educora_entity.using_connection do
        only = ENV['PROFESSOR'].present? ? educora_find_teacher(ENV['PROFESSOR'])&.id : nil
        puts "Modo: #{Educora::WhatsappDelivery::MODES[Educora::Config.whatsapp_mode]} — data #{date.strftime('%d/%m/%Y')}"
        outcomes = Educora::DailySchedule::Dispatcher.new.run_daily(date, only_teacher_id: only)
        puts 'Nenhum professor com aviso ativado.' if outcomes.empty?
        outcomes.each do |o|
          puts "#{o.teacher_name.to_s.ljust(40)} #{o.status}#{o.detail.present? ? " — #{o.detail}" : ''}"
        end
      end
    end

    desc 'Procura alterações na grade já avisada e avisa só os afetados. Ex.: rake educora:grade:alteracoes DATA=2026-12-01'
    task alteracoes: :environment do
      date = educora_date
      educora_entity.using_connection do
        outcomes = Educora::DailySchedule::Dispatcher.new.run_changes(date)
        puts 'Nenhuma alteração a avisar.' if outcomes.empty?
        outcomes.each { |o| puts "#{o.teacher_name.to_s.ljust(40)} #{o.status}#{o.detail.present? ? " — #{o.detail}" : ''}" }
      end
    end

    desc 'Mostra a configuração, a conexão da W-API e os envios do dia'
    task status: :environment do
      date = educora_date
      puts 'Configuração (credenciais nunca são exibidas):'
      Educora::Config.summary.each { |k, v| puts "  #{k}: #{v.nil? ? '-' : v}" }
      status = Educora::WApiClient.new.instance_status
      puts "  wapi_instancia: #{status.inspect}"
      educora_entity.using_connection do
        puts "Envios de #{date.strftime('%d/%m/%Y')}:"
        list = Educora::WhatsappDelivery.for_date(date).order(:created_at).includes(:teacher)
        puts '  (nenhum)' if list.empty?
        list.each do |d|
          puts "  ##{d.id} #{d.purpose_label} | #{d.mode_label} | #{d.teacher&.name} | #{d.masked_destination || '-'} | " \
               "#{d.status_label}#{d.error.present? ? " — #{d.error}" : ''}"
        end
      end
    end

    desc 'Reenvia um envio que falhou. Ex.: rake educora:grade:reenviar ID=12 [CONFIRMAR_INCERTO=sim]'
    task reenviar: :environment do
      educora_entity.using_connection do
        delivery = Educora::WhatsappDelivery.find_by(id: ENV['ID'].to_i)
        abort 'Envio não encontrado.' unless delivery

        gateway = Educora::WhatsappGateway.new(mode: delivery.mode)
        unless gateway.requeue(delivery, confirm_uncertain: ENV['CONFIRMAR_INCERTO'] == 'sim')
          abort "Não reenviado: situação \"#{delivery.status_label}\". Resultado incerto exige CONFIRMAR_INCERTO=sim " \
                '(confira antes se o professor já recebeu).'
        end
        user = delivery.user
        done = gateway.deliver(delivery.id, user&.phone)
        puts "Resultado: #{done&.status_label}#{done&.error.present? ? " — #{done.error}" : ''}"
      end
    end

    desc 'Cria professores e quadro de aulas FICTÍCIOS para demonstração (REMOVER=sim apaga)'
    task dados_demo: :environment do
      educora_entity.using_connection do
        demo = Educora::DailySchedule::DemoData.new
        if ENV['REMOVER'] == 'sim'
          puts "Professores fictícios removidos: #{demo.destroy!}"
        else
          data = demo.create!
          puts 'Dados fictícios criados (prefixo EDUCORA-DEMO):'
          %i[ana bruno carla davi elisa].each { |k| puts "  #{data[k].id.to_s.rjust(6)}  #{data[k].name}" }
          puts 'Aulas fictícias às terças-feiras. Experimente:'
          puts '  rake educora:grade:simular PROFESSOR=Ana DATA=<uma terça-feira letiva>'
        end
      end
    end

    desc 'Roda os cenários de aceitação (dados fictícios, transação desfeita, W-API falsa)'
    task cenarios: :environment do
      ok = educora_entity.using_connection { Educora::DailySchedule::Scenarios.new.run }
      exit(ok ? 0 : 1)
    end
  end

  namespace :demo do
    desc 'Preenche o diário com dados de TESTE (professores, grade, chamadas, conteúdos, notas). SENHA=... define a senha dos professores'
    task popular: :environment do
      password = ENV['SENHA'].presence || 'Professor@2026'
      Entity.active.each do |entity|
        entity.using_connection do
          puts "== #{entity.name}"
          Educora::DemoPlatform.new(password: password).run!.each { |line| puts "- #{line}" }
        end
      end
    end
  end
end
