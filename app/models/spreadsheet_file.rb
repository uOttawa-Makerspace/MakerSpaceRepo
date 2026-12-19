# frozen_string_literal: true

# A report workbook (an Axlsx package) with the name it is sent under, ready to be attached to a mail or sent as a
# download. Every xlsx the app sends goes through here, so each carries the same content type.
class SpreadsheetFile
  CONTENT_TYPE = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

  attr_reader :filename

  def initialize(package, filename)
    @package = package
    @filename = filename
  end

  def bytes
    @package.to_stream.read
  end

  # The value of `attachments[filename]` in a mailer.
  def attachment
    { mime_type: CONTENT_TYPE, content: bytes }
  end

  # The options of `send_data` for the bytes.
  def download_options
    { type: CONTENT_TYPE, filename: filename }
  end
end
