require "aws-sdk-s3"

# Files in MinIO or any S3-compatible store. It owns the key layout
# `{feature}/{visibility}/{scope?}/{yyyy}/{mm}/{name}.{ext}` and decides what is
# public: anonymous reads are allowed only under `*/public/*`. Callers keep
# the key (or its public URL); private files go out as signed URLs.
#
# Without MINIO_* credentials storage is disabled and uploads answer 503.
class ObjectStore
  VISIBILITY = { "avatars" => "public", "branding" => "public", "announcements" => "public", "misc" => "private" }.freeze
  MAX_IMAGE_BYTES = 5.megabytes
  KEY_IN_URL = %r{([a-z0-9_-]+/(?:public|private)/[^?#]+)}i

  class << self
    def instance
      return @instance if defined?(@instance)
      config = Rails.configuration.app
      @instance = config.storage? ? new(config) : nil
    end

    def enabled? = instance.present?
    def url(key) = instance&.url(key)
    def remove_owned(url_or_key, feature) = instance&.remove_owned(url_or_key, feature)

    def key(feature, scope, name, ext, at: Time.current)
      visibility = VISIBILITY.fetch(feature)
      parts = [ feature, visibility, (clean(scope) if scope.present?), at.utc.strftime("%Y"), at.utc.strftime("%m") ].compact
      "#{parts.join('/')}/#{clean(name)}.#{clean(ext)}"
    end

    # Validates image bytes by magic number (never the client mimetype) and
    # stores them; returns [key, public url]. SVG is refused.
    def put_image(body, feature, scope = nil)
      raise ApiError::ImageRequired if body.blank?
      mime, ext = detect_image(body)
      raise ApiError::InvalidImage unless mime
      store = instance or raise ApiError::StorageUnavailable
      key = key(feature, scope, SecureRandom.uuid_v7, ext)
      store.put(key, body, mime)
      [ key, store.url(key) ]
    end

    def detect_image(bytes)
      head = bytes.byteslice(0, 12).b
      if head.start_with?("\xFF\xD8\xFF".b) then [ "image/jpeg", "jpg" ]
      elsif head.start_with?("\x89PNG\r\n\x1A\n".b) then [ "image/png", "png" ]
      elsif head.byteslice(0, 4) == "RIFF" && head.byteslice(8, 4) == "WEBP" then [ "image/webp", "webp" ]
      end
    end

    def key_from_url(value)
      return "" if value.blank?
      return value unless value.match?(%r{\Ahttps?://}i)
      value[KEY_IN_URL, 1].to_s
    end

    private

    def clean(part) = part.to_s.gsub(/[^a-zA-Z0-9_-]/, "")
  end

  attr_reader :bucket

  def initialize(config)
    scheme = config.minio_use_ssl ? "https" : "http"
    internal = "#{scheme}://#{config.minio_endpoint}"
    external = config.minio_public_endpoint.presence || internal
    credentials = { access_key_id: config.minio_access_key, secret_access_key: config.minio_secret_key,
                    region: "us-east-1", force_path_style: true }
    @bucket = config.minio_bucket
    @client = Aws::S3::Client.new(endpoint: internal, **credentials)
    # Signed URLs must be signed for the host the browser will call.
    signer_client = external == internal ? @client : Aws::S3::Client.new(endpoint: external, **credentials)
    @presigner = Aws::S3::Presigner.new(client: signer_client)
    @public_base = config.storage_public_url.presence || "#{external}/#{bucket}"
  end

  # Creates the bucket and allows anonymous GET only under */public/*.
  def ensure_bucket!
    begin
      @client.head_bucket(bucket:)
    rescue Aws::S3::Errors::NotFound, Aws::S3::Errors::NoSuchBucket
      @client.create_bucket(bucket:)
    end
    policy = { Version: "2012-10-17", Statement: [ { Effect: "Allow", Principal: { AWS: [ "*" ] },
      Action: [ "s3:GetObject" ], Resource: [ "arn:aws:s3:::#{bucket}/*/public/*" ] } ] }
    @client.put_bucket_policy(bucket:, policy: policy.to_json)
  end

  def put(key, body, content_type) = @client.put_object(bucket:, key:, body:, content_type:)

  # Idempotent: a missing object is not an error.
  def remove(key) = @client.delete_object(bucket:, key:)

  # Permanent link for public keys, nil for private ones. Absolute URLs pass through.
  def url(key)
    return if key.blank?
    return key if key.match?(%r{\Ahttps?://}i)
    "#{@public_base}/#{key}" if key.split("/", 3)[1] == "public"
  end

  # A time-limited download link: the only way to hand out a private file.
  def signed_url(key, filename: nil, expires_in: 1.hour)
    options = { bucket:, key:, expires_in: expires_in.to_i }
    if filename.present?
      ascii = filename.gsub(/[^\x20-\x7E]+|"/, "_")
      options[:response_content_disposition] = %(attachment; filename="#{ascii}"; filename*=UTF-8''#{ERB::Util.url_encode(filename)})
    end
    @presigner.presigned_url(:get_object, **options)
  end

  # Deletes a file only if it is ours (a key under feature/public/). Failures
  # are swallowed: an orphan file is better than a failed save.
  def remove_owned(url_or_key, feature)
    key = self.class.key_from_url(url_or_key)
    remove(key) if key.start_with?("#{feature}/public/")
  rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError => e
    Rails.logger.warn("object store remove failed: #{e.message}")
  end
end
