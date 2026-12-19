# frozen_string_literal: true

# Recognises errors raised by Active Storage services without referencing the S3 SDK: aws-sdk-s3 is `require: false`,
# so its constants exist only once the S3 service has been loaded. Errors are matched by the names of their classes and
# ancestors instead.
module StorageErrors
  # The S3 error for an object that is gone. Active Storage turns it into ActiveStorage::FileNotFoundError before the
  # first read of a download, but not when the object goes in the middle of a download read in several ranges.
  MISSING_OBJECT_NAMES = %w[Aws::S3::Errors::NoSuchKey].freeze

  # True when +error+ is an instance of a class named in +names+, or of a subclass of one.
  def self.named?(error, names)
    error.class.ancestors.map(&:name).intersect?(names)
  end

  AWS_ERROR_BASES = %w[Aws::Errors::ServiceError Seahorse::Client::NetworkingError].freeze

  # True when +error+ is a failure of the storage service or of the network under it: an Active Storage error, a system
  # call, IO, timeout, socket or TLS error, or an AWS service or networking error. Anything else is a bug.
  def self.failure?(error)
    [ActiveStorage::Error, SystemCallError, IOError, Timeout::Error, SocketError, OpenSSL::SSL::SSLError].any? { |k| error.is_a?(k) } ||
      named?(error, AWS_ERROR_BASES)
  end

  # True when +error+ says the stored file is not there, on any service.
  def self.missing_file?(error)
    error.is_a?(ActiveStorage::FileNotFoundError) || named?(error, MISSING_OBJECT_NAMES)
  end
end
