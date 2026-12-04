require "csv"

# CSV import of users (header email,fullName,role): a preview that reports
# every problem per row, then creation of the valid rows (invited by email).
class UserImport
  Invalid = ApiError.define(:bad_request, "INVALID_IMPORT_FILE", "Import file is invalid")
  MAX_ROWS = 1000
  MAX_BYTES = 1_000_000
  HEADER_ERROR = "header must have email,fullName,role".freeze

  Row = Data.define(:row, :email, :full_name, :role, :role_id, :errors) do
    def valid? = errors.empty?
    def as_json(*) = { row:, email:, fullName: full_name, role:, errors: }
  end

  def self.parse(data)
    text = data.to_s.dup.force_encoding("UTF-8").delete_prefix("﻿")
    table = CSV.parse(text, col_sep: delimiter(text))
    table.pop while table.any? && table.last.all?(&:blank?)
    new(table)
  rescue CSV::MalformedCSVError, ArgumentError => e
    raise Invalid.new(message: "Import file is invalid: #{e.message}")
  end

  # `;` when the header line has more semicolons than commas (Excel locales).
  def self.delimiter(text)
    header = text.lines.first.to_s.gsub(/"[^"]*"/, "")
    header.count(";") > header.count(",") ? ";" : ","
  end

  def initialize(table)
    raise Invalid.new(message: "Import file is invalid: #{HEADER_ERROR}") if table.empty?
    @columns = table.first.each_with_index.to_h { |name, i| [ name.to_s.strip.downcase, i ] }
    raise Invalid.new(message: "Import file is invalid: #{HEADER_ERROR}") unless %w[email fullname role].all? { @columns.key?(it) }
    @body = table.drop(1)
    raise Invalid.new(message: "Import file is invalid: max #{MAX_ROWS} rows") if @body.size > MAX_ROWS
  end

  # Checks every row against roles, existing emails and duplicates in the file.
  def rows
    @rows ||= begin
      role_ids = Role.pluck(:name, :id).to_h { |name, id| [ name.downcase, id ] }
      taken = User.where(email: @body.map { cell(it, "email").downcase }).pluck(:email).to_set
      @body.each_with_index.map do |values, i|
        email, name, role = cell(values, "email").downcase, cell(values, "fullname"), cell(values, "role")
        errors = []
        errors << "email: invalid email" unless email.match?(URI::MailTo::EMAIL_REGEXP)
        errors << "fullName: must be 1-100 characters" unless name.size.between?(1, 100)
        role_id = role_ids[role.downcase]
        errors << "unknown role #{role.inspect}" unless role_id
        errors << "email already exists" if errors.empty? && taken.include?(email)
        taken << email if errors.empty?
        Row.new(row: i + 2, email:, full_name: name, role:, role_id:, errors:)
      end
    end
  end

  # Returns { created:, errors: [{ row:, message: }] }.
  # One transaction: the import lands whole or not at all (invite mails are
  # enqueued in the same database, so they roll back with it). A row that
  # turned invalid since the preview (e.g. the email got taken) is reported
  # instead of aborting.
  def import!
    created = 0
    errors = []
    User.transaction do
      rows.each do |row|
        next errors << { row: row.row, message: row.errors.join("; ") } unless row.valid?
        User.transaction(requires_new: true) do
          User.create_by_admin!(email: row.email, full_name: row.full_name, role_id: row.role_id)
        end
        created += 1
      rescue ApiError, ActiveRecord::RecordInvalid => e
        errors << { row: row.row, message: e.message }
      end
    end
    { created:, errors: }
  end

  private

  def cell(values, column) = values[@columns[column]].to_s.strip
end
