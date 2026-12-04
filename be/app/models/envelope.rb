# The response envelope every JSON answer uses: {data, meta?, error?, status}.
# `status.messageInd` is the Indonesian copy the UI shows.
module Envelope
  STATUS_NAMES = {
    200 => "OK", 201 => "Created", 204 => "No Content", 400 => "Bad Request", 401 => "Unauthorized",
    403 => "Forbidden", 404 => "Not Found", 409 => "Conflict", 413 => "Request Entity Too Large",
    422 => "Unprocessable Entity", 429 => "Too Many Requests", 500 => "Internal Server Error",
    503 => "Service Unavailable"
  }.freeze

  # Keyed by error code, message or status name (first hit wins).
  MESSAGE_IND = {
    "OK" => "OK",
    "Created" => "Berhasil dibuat",
    "Bad Request" => "Permintaan tidak valid",
    "Unauthorized" => "Belum terautentikasi",
    "Forbidden" => "Tidak memiliki akses",
    "Not Found" => "Data tidak ditemukan",
    "Conflict" => "Terjadi konflik data",
    "Request Entity Too Large" => "Ukuran data terlalu besar",
    "Unprocessable Entity" => "Data tidak dapat diproses",
    "Too Many Requests" => "Terlalu banyak permintaan",
    "Internal Server Error" => "Terjadi kesalahan server",
    "Service Unavailable" => "Layanan belum siap",
    "NOT_READY" => "Layanan belum siap",
    "NOT_FOUND" => "Data tidak ditemukan",
    "CONFLICT" => "Terjadi konflik data",
    "TOO_MANY_REQUESTS" => "Terlalu banyak percobaan, coba lagi nanti",
    "MISSING_REFRESH_TOKEN" => "Refresh token tidak ditemukan",
    "INVALID_CREDENTIALS" => "Email atau password salah",
    "INVALID_REFRESH_TOKEN" => "Refresh token tidak valid atau sudah kedaluwarsa",
    "REFRESH_TOKEN_REUSE_DETECTED" => "Refresh token digunakan ulang; sesi dicabut",
    "SESSION_USER_NOT_FOUND" => "Sesi pengguna tidak ditemukan atau tidak aktif",
    "PERMISSION_NOT_DECLARED" => "Permission route belum dideklarasikan",
    "NOT_AUTHENTICATED" => "Belum terautentikasi",
    "PERMISSION_NOT_GRANTED" => "Permission tidak diberikan",
    "TEAM_SCOPE_UNAVAILABLE" => "Scope team membutuhkan provider hierarki",
    "ROLE_NOT_FOUND" => "Role tidak ditemukan",
    "ROLE_NAME_TAKEN" => "Nama role sudah dipakai",
    "SYSTEM_ROLE_IMMUTABLE" => "System role tidak dapat diubah",
    "ROLE_IN_USE" => "Role masih dipakai pengguna",
    "LAST_PERMISSION_HOLDER" => "Permission harus punya minimal satu pemegang",
    "USER_NOT_FOUND" => "Pengguna tidak ditemukan",
    "EMAIL_TAKEN" => "Email sudah digunakan",
    "CANNOT_MODIFY_SELF" => "Tidak dapat mengubah role atau menonaktifkan diri sendiri",
    "INVALID_ROLE" => "Role tidak valid",
    "VALIDATION_ERROR" => "Validasi gagal",
    "INVALID_TOKEN" => "Token tidak valid atau sudah kedaluwarsa",
    "INVALID_TWO_FACTOR_CODE" => "Kode verifikasi dua langkah salah",
    "STORAGE_UNAVAILABLE" => "Penyimpanan file belum dikonfigurasi"
  }.freeze

  module_function

  def status(code, type, message: nil, error_code: nil)
    name = STATUS_NAMES.fetch(code) { Rack::Utils::HTTP_STATUS_CODES.fetch(code, "Unknown") }
    message = name if message.blank?
    {
      code:, name:, type:, message:,
      messageInd: MESSAGE_IND[error_code] || MESSAGE_IND[message] || MESSAGE_IND[name] || message,
      timeStamp: Time.current.in_time_zone("Asia/Jakarta").iso8601(3)
    }
  end

  def success(code, data, meta = nil)
    { data:, meta:, status: status(code, "SUCCESS") }.tap { it.delete(:meta) if meta.nil? }
  end

  def error(err)
    {
      data: nil,
      error: { code: err.code, detail: err.detail.presence }.compact,
      status: status(err.status, "ERROR", message: err.message, error_code: err.code)
    }
  end

  # Pagination metadata; `extra` adds keys such as unreadCount.
  def page_meta(total, page, limit, **extra)
    { total:, page:, limit:, totalPages: [ (total + limit - 1) / limit, 1 ].max, **extra }
  end
end

