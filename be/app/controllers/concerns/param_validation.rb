# Validates request input at the trust boundary and answers 400
# VALIDATION_ERROR ("field: problem; ...") when it breaks a rule. Model
# validations cover what is persisted; this covers the rest (login, tokens,
# query strings) and the type checks JSON needs.
module ParamValidation
  EMAIL = URI::MailTo::EMAIL_REGEXP
  UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
  SIX_DIGITS = /\A\d{6}\z/

  private

  # Returns only the keys present in the input, so PATCH can tell "omitted"
  # from "null". Rules: required:, type: (:string :boolean :integer :number
  # :array :hash), length:, format:, in:, range:, trim:, uuid:, email:, url:.
  def validated(source = input, **rules)
    source = source.respond_to?(:to_unsafe_h) ? source.to_unsafe_h : source.to_h
    errors = []
    values = {}
    rules.each do |key, rule|
      name = key.to_s
      unless source.key?(name)
        errors << "#{name}: required" if rule[:required]
        next
      end
      value = source[name]
      value = value.strip if rule[:trim] && value.is_a?(String)
      if value.nil? || value == ""
        errors << "#{name}: required" if rule[:required]
        values[key] = rule[:type] == :string || rule[:type].nil? ? value.presence : nil
        next
      end
      problem = check(value, rule)
      problem ? errors << "#{name}: #{problem}" : values[key] = value
    end
    raise ApiError::Validation, errors.join("; ") if errors.any?
    values
  end

  def check(value, rule)
    type = rule[:type] || :string
    return "must be a #{type}" unless type_ok?(value, type)
    return "must be one of #{rule[:in].join(', ')}" if rule[:in] && !rule[:in].include?(value)
    return "must be a UUID" if rule[:uuid] && !value.match?(UUID)
    return "must be an email" if rule[:email] && !value.match?(EMAIL)
    return "must be a URL" if rule[:url] && !url?(value)
    return "is invalid" if rule[:format] && !value.match?(rule[:format])
    if (length = rule[:length])
      size = value.is_a?(String) ? value.each_char.count : value.size
      return "length must be #{length.min}-#{length.max}" unless length.cover?(size)
    end
    return "must be between #{rule[:range].min} and #{rule[:range].max}" if rule[:range] && !rule[:range].cover?(value)
    nil
  end

  def type_ok?(value, type)
    case type
    when :string then value.is_a?(String)
    when :boolean then [ true, false ].include?(value)
    when :integer then value.is_a?(Integer)
    when :number then value.is_a?(Numeric)
    when :array then value.is_a?(Array)
    when :hash then value.is_a?(Hash)
    end
  end

  def url?(value)
    uri = URI.parse(value)
    uri.is_a?(URI::HTTP) && uri.host.present?
  rescue URI::InvalidURIError
    false
  end

  # Query string + body, without the routing keys Rails mixes into `params`
  # (`action` and `controller` are real field names here: bulk, audit filter).
  def input = @input ||= request.query_parameters.merge(request.request_parameters).with_indifferent_access

  # The JSON body as a Hash. Rails wraps a top-level array or scalar as
  # {"_json" => ...}; that is not an object, so it is refused.
  def json_object
    body = request.request_parameters
    raise ApiError::Validation, "body: invalid JSON" if !body.is_a?(Hash) || body.key?("_json")
    body
  end

  def password_rule = { required: true, length: Policy::PASSWORD_LENGTH }

  # The :id path segment must be a UUID.
  def uuid_param(name = :id)
    value = params[name].to_s
    raise ApiError::Validation, "#{name}: must be a UUID" unless value.match?(UUID)
    value
  end

  # page (>= 1, default 1), limit (1-100, default 20), search (trimmed, <= 100).
  def pagination
    page = integer_query(:page, 1, 1..)
    limit = integer_query(:limit, 20, 1..100)
    search = input[:search].to_s.strip
    raise ApiError::Validation, "search: length must be 0-100" if search.size > 100
    [ page, limit, search.presence ]
  end

  def integer_query(name, default, range)
    raw = input[name]
    return default if raw.blank?
    value = Integer(raw.to_s, 10)
    raise ArgumentError unless range.cover?(value)
    value
  rescue ArgumentError
    raise ApiError::Validation, "#{name}: must be an integer in #{range}"
  end

  # Optional query param restricted to a set of values.
  def query_in(name, allowed)
    value = input[name].presence
    raise ApiError::Validation, "#{name}: must be one of #{allowed.join(', ')}" if value && !allowed.include?(value)
    value
  end

  def query_uuid(name)
    value = input[name].presence
    raise ApiError::Validation, "#{name}: must be a UUID" if value && !value.match?(UUID)
    value
  end

  def query_string(name, max:)
    value = input[name].to_s
    raise ApiError::Validation, "#{name}: length must be 0-#{max}" if value.size > max
    value.presence
  end
end
