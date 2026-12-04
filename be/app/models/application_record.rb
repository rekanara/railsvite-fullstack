class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class
  # With strict loading on (tests), only N+1 patterns raise; a single record
  # may still load its associations lazily.
  self.strict_loading_mode = :n_plus_one_only

  # Time-ordered UUIDv7 keys (the column default is a v4 fallback).
  before_create { self.id ||= SecureRandom.uuid_v7 if self.class.columns_hash["id"]&.sql_type == "uuid" }
end
