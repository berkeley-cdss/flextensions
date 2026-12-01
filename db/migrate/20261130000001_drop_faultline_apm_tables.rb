# Faultline's performance monitoring (enable_apm) is off, so nothing reads or
# writes these tables. Rolling back recreates them empty.
class DropFaultlineApmTables < ActiveRecord::Migration[8.1]
  def up
    # Profiles hold a foreign key to traces, so they go first.
    drop_table :faultline_request_profiles
    drop_table :faultline_request_traces
  end

  def down
    create_table :faultline_request_traces do |t|
      t.string :endpoint, null: false
      t.string :http_method, null: false
      t.string :path
      t.integer :status
      t.float :duration_ms
      t.float :db_runtime_ms
      t.float :view_runtime_ms
      t.integer :db_query_count, default: 0
      t.datetime :created_at, null: false
      t.json :spans
      t.boolean :has_profile, default: false

      t.index :endpoint
      t.index :created_at
      t.index [ :endpoint, :created_at ]
    end

    create_table :faultline_request_profiles do |t|
      t.references :request_trace, null: false,
                                   foreign_key: { to_table: :faultline_request_traces, on_delete: :cascade }
      t.text :profile_data, null: false
      t.string :mode, default: 'cpu'
      t.integer :samples, default: 0
      t.float :interval_ms
      t.datetime :created_at, null: false
    end
  end
end
