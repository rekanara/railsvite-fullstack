class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  # Time-ordered UUIDv7 keys (the column default is a v4 fallback).
  before_create { self.id ||= SecureRandom.uuid_v7 if self.class.columns_hash["id"]&.sql_type == "uuid" }
end
