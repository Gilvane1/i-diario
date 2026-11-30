module Educora
  # Telefones brasileiros para WhatsApp: normaliza para 55 + DDD + número.
  module Phone
    VALID_DDDS = %w[
      11 12 13 14 15 16 17 18 19 21 22 24 27 28 31 32 33 34 35 37 38 41 42 43 44 45 46 47 48 49
      51 53 54 55 61 62 63 64 65 66 67 68 69 71 73 74 75 77 79 81 82 83 84 85 86 87 88 89
      91 92 93 94 95 96 97 98 99
    ].freeze

    module_function

    # Devolve "55DDNNNNNNNNN" (celular) ou nil quando inválido.
    def normalize(raw)
      digits = raw.to_s.gsub(/\D/, '')
      return nil if digits.empty?

      digits = digits.sub(/\A0+/, '')
      digits = digits[2..-1] if digits.length == 13 && digits.start_with?('55')
      digits = digits[2..-1] if digits.length == 12 && digits.start_with?('55')
      return nil unless digits.length == 11

      ddd = digits[0, 2]
      number = digits[2..-1]
      return nil unless VALID_DDDS.include?(ddd)
      return nil unless number.start_with?('9')
      return nil if number.chars.uniq.size == 1

      "55#{ddd}#{number}"
    end

    def valid?(raw)
      normalize(raw).present?
    end

    # "55 11 9****-4321" — nunca registrar o número completo.
    def mask(normalized)
      return nil if normalized.blank?

      digits = normalized.to_s.gsub(/\D/, '')
      return '***' if digits.length < 8

      "#{digits[0, 2]} #{digits[2, 2]} #{digits[4]}****-#{digits[-4..-1]}"
    end

    # Para exibir ao próprio dono: (11) 98765-4321
    def pretty(normalized)
      return nil if normalized.blank?

      d = normalized.to_s.gsub(/\D/, '')[2..-1]
      "(#{d[0, 2]}) #{d[2, 5]}-#{d[7, 4]}"
    end
  end
end
