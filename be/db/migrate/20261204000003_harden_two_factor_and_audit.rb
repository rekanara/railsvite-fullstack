class HardenTwoFactorAndAudit < ActiveRecord::Migration[8.1]
  def change
    # Last accepted TOTP time step: a code is accepted once, never replayed.
    add_column :two_factors, :last_used_step, :bigint
    # Audit rows outlive their actor (users are only soft-deleted today).
    add_foreign_key :audit_logs, :users, column: :actor_id, on_delete: :nullify
  end
end
