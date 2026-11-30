# Educora — "Minha grade de hoje".
# Apenas cria tabelas novas; nenhuma tabela existente do i-Diário é alterada.
class CreateEducoraDailyScheduleTables < ActiveRecord::Migration[5.0]
  def change
    # Horário de cada aula por escola e turno (1ª aula 07:30–08:20 ...).
    create_table :educora_lesson_times do |t|
      t.integer :unity_id, null: false
      t.string :period, null: false          # mesmos valores de Periods (1..5)
      t.integer :lesson_number, null: false
      t.time :start_time, null: false
      t.time :end_time, null: false
      t.integer :author_id
      t.timestamps
    end
    add_index :educora_lesson_times, [:unity_id, :period, :lesson_number],
              unique: true, name: 'idx_educora_lesson_times_unique'

    # Sala da turma (texto livre: "Sala 04", "Laboratório").
    create_table :educora_classroom_rooms do |t|
      t.integer :classroom_id, null: false
      t.string :room, null: false, limit: 60
      t.integer :author_id
      t.timestamps
    end
    add_index :educora_classroom_rooms, :classroom_id, unique: true

    # Substituição com período: a aula do quadro passa ao substituto nas datas indicadas.
    create_table :educora_lesson_substitutions do |t|
      t.integer :lessons_board_lesson_weekday_id, null: false
      t.integer :substitute_teacher_id, null: false
      t.date :start_date, null: false
      t.date :end_date, null: false
      t.string :reason, limit: 200
      t.integer :author_id
      t.datetime :discarded_at
      t.timestamps
    end
    add_index :educora_lesson_substitutions, [:substitute_teacher_id, :start_date, :end_date],
              name: 'idx_educora_substitutions_substitute'
    add_index :educora_lesson_substitutions, :lessons_board_lesson_weekday_id,
              name: 'idx_educora_substitutions_lesson'

    # Sábado (ou outro dia extra) letivo: qual dia da semana do quadro ele segue.
    create_table :educora_school_day_schedules do |t|
      t.integer :unity_id, null: false
      t.date :date, null: false
      t.string :follows_weekday, null: false # monday..friday
      t.integer :author_id
      t.timestamps
    end
    add_index :educora_school_day_schedules, [:unity_id, :date], unique: true,
              name: 'idx_educora_school_day_schedules_unique'

    # Preferência do professor (desligado por padrão).
    create_table :educora_teacher_notification_settings do |t|
      t.integer :user_id, null: false
      t.boolean :daily_schedule_enabled, null: false, default: false
      t.timestamps
    end
    add_index :educora_teacher_notification_settings, :user_id, unique: true,
              name: 'idx_educora_teacher_notification_user'

    # Registro de cada mensagem (simulada, de teste ou real).
    create_table :educora_whatsapp_deliveries do |t|
      t.string :unique_key, null: false, limit: 191
      t.string :purpose, null: false, limit: 40     # daily_schedule | schedule_change
      t.string :mode, null: false, limit: 15        # simulation | test | production
      t.string :network_key, null: false, limit: 80 # rede (entidade)
      t.integer :teacher_id
      t.integer :user_id
      t.date :reference_date, null: false
      t.string :status, null: false, limit: 20, default: 'pending'
      t.string :masked_destination, limit: 30
      t.text :message
      t.text :snapshot                              # JSON da grade enviada (para detectar mudanças)
      t.string :provider_message_id, limit: 120
      t.string :error, limit: 500
      t.integer :attempts, null: false, default: 0
      t.datetime :processing_started_at
      t.datetime :accepted_at
      t.datetime :delivered_at                      # só com confirmação de entrega (webhook)
      t.timestamps
    end
    add_index :educora_whatsapp_deliveries, :unique_key, unique: true
    add_index :educora_whatsapp_deliveries, [:reference_date, :purpose, :status],
              name: 'idx_educora_deliveries_date_purpose'
    add_index :educora_whatsapp_deliveries, [:teacher_id, :reference_date],
              name: 'idx_educora_deliveries_teacher_date'
  end
end
