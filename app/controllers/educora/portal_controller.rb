module Educora
  # Entrada única da Educora (portal no i-Educar), no modelo: entrar -> perfil -> lista de escolas -> ABRIR.
  # - verificar: chamado SÓ pelo servidor do portal (assinatura HMAC com segredo compartilhado). Confere a senha
  #   com as regras do Devise (conta ativa, bloqueio por tentativas) e devolve as escolas do professor e um
  #   código de uso único (10 min) para entrar sem digitar a senha de novo.
  # - entrar: o navegador chega com o código e a escola escolhida; o perfil já abre naquela escola.
  class PortalController < ApplicationController
    skip_before_action :authenticate_user!
    skip_before_action :check_entity_status, raise: false

    TOKEN_TTL = 600
    MAX_ATTEMPTS = 10

    def verificar
      return head(:not_found) if secret.blank?
      return render(json: { ok: false }, status: :unauthorized) unless signature_ok?

      credentials = params[:credentials].to_s.strip
      if throttled?(credentials)
        return render(json: { ok: false, motivo: 'muitas_tentativas' }, status: :too_many_requests)
      end

      user = credentials.present? ? User.find_for_authentication(credentials: credentials) : nil
      valid = user && user.valid_for_authentication? { user.valid_password?(params[:password].to_s) } && user.active_for_authentication?
      return render(json: { ok: false }) unless valid

      token = SecureRandom.urlsafe_base64(32)
      Sidekiq.redis { |r| r.set(token_key(token), "#{current_entity.id}:#{user.id}", ex: TOKEN_TTL) }
      render json: { ok: true, token: token, nome: user.first_name.presence || user.logged_as,
                     professor: user.teacher_id.present?, escolas: teacher_school_codes(user) }
    end

    def entrar
      token = params[:token].to_s
      value = token.present? ? Sidekiq.redis { |r| r.multi { |m| m.get(token_key(token)); m.del(token_key(token)) } }.first : nil
      entity_id, user_id = value.to_s.split(':').map(&:to_i)
      user = User.find_by(id: user_id) if value.present? && entity_id == current_entity&.id
      unless user&.active_for_authentication?
        redirect_to new_user_session_path, alert: 'Acesso expirado. Entre novamente pela Educora.'
        return
      end
      select_school(user, params[:escola].to_s)
      sign_in(user)
      redirect_to root_path
    end

    private

    def secret
      ENV['EDUCORA_PORTAL_SECRET'].to_s
    end

    def signature_ok?
      ts = params[:ts].to_i
      return false if (Time.now.to_i - ts).abs > 60

      expected = OpenSSL::HMAC.hexdigest('SHA256', secret, [params[:credentials], ts].join('|'))
      ActiveSupport::SecurityUtils.secure_compare(expected, params[:sig].to_s)
    end

    def throttled?(credentials)
      key = "educora:portal:tentativas:#{Digest::SHA256.hexdigest(credentials.downcase)}"
      count = Sidekiq.redis { |r| r.multi { |m| m.incr(key); m.expire(key, 600) } }.first.to_i
      count > MAX_ATTEMPTS
    end

    def token_key(token)
      "educora:portal:token:#{Digest::SHA256.hexdigest(token)}"
    end

    def teacher_links(user)
      return TeacherDisciplineClassroom.none if user.teacher_id.blank?

      TeacherDisciplineClassroom.joins(classroom: :unity)
                                .where(teacher_id: user.teacher_id, active: true, year: Date.current.year)
    end

    # Escolas (código da escola no i-Educar = api_code da unidade) onde o professor tem turma ativa no ano.
    def teacher_school_codes(user)
      teacher_links(user).distinct.pluck('unities.api_code').compact.map(&:to_s)
    end

    # Deixa o perfil do professor já na escola escolhida (primeira turma/disciplina dele nessa escola).
    def select_school(user, school_api_code)
      return if school_api_code.blank?

      tdc = teacher_links(user).where(unities: { api_code: school_api_code }).includes(:classroom, :discipline).order(:id).first
      return unless tdc

      unity_id = tdc.classroom.unity_id
      user_role = user.user_roles.joins(:role).where(unity_id: unity_id, roles: { access_level: AccessLevel::TEACHER }).first
      return unless user_role

      user.update_columns(current_user_role_id: user_role.id, current_unity_id: unity_id, current_classroom_id: tdc.classroom_id,
                          current_discipline_id: tdc.discipline_id, current_knowledge_area_id: tdc.discipline&.knowledge_area_id,
                          current_school_year: Date.current.year)
    end
  end
end
