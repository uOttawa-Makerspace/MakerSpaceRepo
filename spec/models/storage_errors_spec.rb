# frozen_string_literal: true

require "rails_helper"

RSpec.describe StorageErrors, type: :model, mutant_expression: "StorageErrors*" do
  def aws_error(base_name)
    base = Class.new(StandardError)
    base.define_singleton_method(:name) { base_name }
    Class.new(base) { def self.name = "Aws::S3::Errors::Whatever" }
  end

  describe ".failure?" do
    [ActiveStorage::FileNotFoundError, ActiveStorage::IntegrityError, Errno::ECONNRESET, IOError, Timeout::Error,
     SocketError, OpenSSL::SSL::SSLError].each do |error|
      it("is true for #{error}") { expect(described_class.failure?(error.new("x"))).to be(true) }
    end

    it "is true for an AWS service error or networking error, found through its ancestors" do
      expect(described_class.failure?(aws_error("Aws::Errors::ServiceError").new)).to be(true)
      expect(described_class.failure?(aws_error("Seahorse::Client::NetworkingError").new)).to be(true)
    end

    it "is false for a bug and for an unrelated class" do
      expect(described_class.failure?(NoMethodError.new("x"))).to be(false)
      expect(described_class.failure?(aws_error("Other::Base").new)).to be(false)
    end
  end

  describe ".missing_file?" do
    it "is true for a missing Active Storage file and for the S3 missing key, even by subclass" do
      expect(described_class.missing_file?(ActiveStorage::FileNotFoundError.new)).to be(true)
      expect(described_class.missing_file?(aws_error("Aws::S3::Errors::NoSuchKey").new)).to be(true)
    end

    it "is false for another failure" do
      expect(described_class.missing_file?(IOError.new)).to be(false)
    end
  end

  describe "subclasses" do
    it "treats a subclass of the missing-file error as a missing file" do
      expect(described_class.missing_file?(Class.new(ActiveStorage::FileNotFoundError).new)).to be(true)
    end
  end
end
