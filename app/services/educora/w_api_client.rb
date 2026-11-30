require 'net/http'
require 'json'

module Educora
  # Cliente mínimo da W-API (https://docs.w-api.app/llms.txt):
  #   POST {base}/v1/message/send-text?instanceId=ID
  #   Authorization: Bearer TOKEN
  #   { "phone": "55DDDNUMERO", "message": "texto" }
  #   resposta: { instanceId, messageId, insertedId }
  # A documentação não descreve os códigos de erro: qualquer resposta fora de 2xx é falha.
  class WApiClient
    Result = Struct.new(:status, :message_id, :error, keyword_init: true) do
      def accepted?
        status == 'accepted'
      end
    end

    def initialize(base_url: Config.wapi_base_url, instance_id: Config.wapi_instance_id,
                   token: Config.wapi_token, timeout: Config.wapi_timeout)
      @base_url = base_url
      @instance_id = instance_id
      @token = token
      @timeout = timeout
    end

    def configured?
      @instance_id.present? && @token.present?
    end

    def send_text(phone, message)
      return Result.new(status: 'failed', error: 'W-API não configurada (WAPI_INSTANCE_ID/WAPI_TOKEN)') unless configured?

      uri = URI("#{@base_url}/v1/message/send-text")
      uri.query = URI.encode_www_form(instanceId: @instance_id)
      request = Net::HTTP::Post.new(uri)
      request['Authorization'] = "Bearer #{@token}"
      request['Content-Type'] = 'application/json'
      request['Accept'] = 'application/json'
      request.body = { phone: phone, message: message }.to_json

      response = http_for(uri).request(request)
      parse(response)
    rescue Net::OpenTimeout, Errno::ECONNREFUSED, Errno::EHOSTUNREACH, SocketError => e
      # Não chegou a enviar: é seguro tentar de novo.
      Result.new(status: 'failed', error: "Sem conexão com a W-API (#{e.class.name})")
    rescue Net::ReadTimeout, Net::WriteTimeout, EOFError, Errno::ECONNRESET => e
      # Pode ter sido aceita: conferir antes de repetir.
      Result.new(status: 'uncertain', error: "Tempo esgotado aguardando a W-API (#{e.class.name})")
    end

    def instance_status
      return { configured: false } unless configured?

      uri = URI("#{@base_url}/v1/instance/status-instance")
      uri.query = URI.encode_www_form(instanceId: @instance_id)
      request = Net::HTTP::Get.new(uri)
      request['Authorization'] = "Bearer #{@token}"
      response = http_for(uri).request(request)
      body = safe_json(response.body)
      { configured: true, http: response.code.to_i, connected: body['connected'] }
    rescue StandardError => e
      { configured: true, error: e.class.name }
    end

    private

    def http_for(uri)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = 5
      http.read_timeout = @timeout
      http.write_timeout = @timeout if http.respond_to?(:write_timeout=)
      http
    end

    def parse(response)
      body = safe_json(response.body)
      code = response.code.to_i

      if code.between?(200, 299)
        id = body['messageId'].presence || body['insertedId'].presence
        Result.new(status: 'accepted', message_id: id&.to_s)
      else
        detail = body['message'].presence || body['error'].presence || 'sem detalhe'
        Result.new(status: 'failed', error: "W-API respondeu HTTP #{code}: #{detail.to_s[0, 200]}")
      end
    end

    def safe_json(text)
      JSON.parse(text.to_s)
    rescue JSON::ParserError
      {}
    end
  end
end
