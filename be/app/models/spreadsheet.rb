require "csv"

# CSV / XLSX downloads.
module Spreadsheet
  module_function

  # UTF-8 with BOM (Excel), CRLF rows, formula injection neutralised.
  def csv(rows)
    "﻿" + CSV.generate(row_sep: "\r\n") { |out| rows.each { out << it.map { safe_cell(it) } } }
  end

  def xlsx(rows, sheet:)
    require "caxlsx"
    package = Axlsx::Package.new
    package.workbook.add_worksheet(name: sheet.first(31)) do |ws|
      rows.each { ws.add_row(it.map { it&.to_s }, types: :string, escape_formulas: true) }
    end
    package.to_stream.read
  end

  def safe_cell(value)
    text = value.respond_to?(:iso8601) ? value.utc.iso8601(3) : value.to_s
    text.start_with?("=", "+", "-", "@", "\t", "\r") ? "'#{text}" : text
  end
end
