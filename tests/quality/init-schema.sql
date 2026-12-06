-- Quality M1-M5 schema-only snapshot. No demo seeds; Flyway is disabled.

-- V101 bootstrap INSERT is intentionally excluded. V103 DROP NOT NULL changes nullability only.

-- Source: V1__initial_schema.sql

CREATE TABLE IF NOT EXISTS users (
    id BIGSERIAL PRIMARY KEY,
    email VARCHAR(255) NOT NULL,
    password_hash VARCHAR(255) NOT NULL,
    first_name VARCHAR(100) NOT NULL,
    last_name VARCHAR(100) NOT NULL,
    role VARCHAR(30) NOT NULL,
    gdpr_consent_accepted BOOLEAN NOT NULL DEFAULT FALSE,
    gdpr_consent_accepted_at TIMESTAMP,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,

    date_of_birth VARCHAR(50) NOT NULL DEFAULT '',
    user_type VARCHAR(50) NOT NULL DEFAULT 'PATIENT',
    medical_conditions TEXT,
    allergies TEXT,
    height DOUBLE PRECISION,
    weight DOUBLE PRECISION,
    blood_type VARCHAR(10),
    emergency_contact_name VARCHAR(255),
    emergency_contact_phone VARCHAR(255),
    chronic_conditions TEXT,
    past_surgeries TEXT,
    family_history TEXT,
    vaccinations TEXT,
    organ_donor BOOLEAN,
    doctor_name VARCHAR(255),
    doctor_clinic VARCHAR(255),
    doctor_phone VARCHAR(255),
    insurance_provider VARCHAR(255),
    insurance_policy_number VARCHAR(255),
    profile_photo_base64 TEXT,
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS health_entries (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    entry_date DATE NOT NULL,
    wellbeing_score INTEGER NOT NULL,
    energy_level INTEGER,
    stress_level INTEGER,
    mood VARCHAR(100),
    symptoms TEXT,
    doctor_notes TEXT,
    weight DOUBLE PRECISION,
    heart_rate INTEGER,
    systolic_bp INTEGER,
    diastolic_bp INTEGER,
    blood_glucose DOUBLE PRECISION,
    body_temperature DOUBLE PRECISION,
    spO2 INTEGER,
    water_intake_ml INTEGER,
    calories_consumed INTEGER,
    alcohol_units DOUBLE PRECISION,
    pain_level INTEGER,
    bedtime TIME,
    wake_time TIME,
    sleep_quality_stars INTEGER,
    tags TEXT,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,

    sleep_hours DOUBLE PRECISION,
    sleep_quality VARCHAR(50),

    CONSTRAINT fk_health_entries_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT ck_health_entries_wellbeing CHECK (wellbeing_score BETWEEN 1 AND 10)
);

CREATE TABLE IF NOT EXISTS medicines (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    name VARCHAR(255) NOT NULL,
    dosage VARCHAR(255) NOT NULL,
    frequency VARCHAR(100) NOT NULL,
    reason TEXT,
    start_date DATE,
    end_date DATE,
    side_effects TEXT,
    item_type VARCHAR(30) NOT NULL DEFAULT 'MEDICATION',
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_medicines_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT ck_medicines_item_type CHECK (item_type IN ('MEDICATION', 'VITAMIN', 'SUPPLEMENT', 'OTHER'))
);

CREATE TABLE IF NOT EXISTS wearable_devices (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    device_name VARCHAR(255) NOT NULL,
    device_type VARCHAR(50) NOT NULL,
    device_id VARCHAR(255) NOT NULL,
    serial_number VARCHAR(255),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    last_sync_time TIMESTAMP,
    connected_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_wearable_devices_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT ux_wearable_devices_device_id UNIQUE (device_id),
    CONSTRAINT ck_wearable_devices_device_type CHECK (
        device_type IN (
            'SMARTWATCH',
            'FITNESS_TRACKER',
            'HEART_MONITOR',
            'BLOOD_PRESSURE_MONITOR',
            'GLUCOSE_MONITOR',
            'SLEEP_TRACKER',
            'OTHER'
        )
    )
);

CREATE TABLE IF NOT EXISTS dose_logs (
    id BIGSERIAL PRIMARY KEY,
    medicine_id BIGINT NOT NULL,
    scheduled_time TIMESTAMP NOT NULL,
    taken_time TIMESTAMP,
    status VARCHAR(20) NOT NULL,
    note TEXT,
    CONSTRAINT fk_dose_logs_medicine FOREIGN KEY (medicine_id) REFERENCES medicines(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS sleep_records (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    sleep_date DATE NOT NULL,
    duration_minutes INTEGER NOT NULL,
    quality_score INTEGER,
    source VARCHAR(100),
    CONSTRAINT fk_sleep_records_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS activity_logs (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    activity_date DATE NOT NULL,
    steps INTEGER,
    calories INTEGER,
    heart_rate_avg INTEGER,
    source VARCHAR(100),
    CONSTRAINT fk_activity_logs_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX IF NOT EXISTS ux_users_email ON users(email);
CREATE INDEX IF NOT EXISTS ix_health_entries_user_date ON health_entries(user_id, entry_date);
CREATE INDEX IF NOT EXISTS ix_medicines_user_active ON medicines(user_id, is_active);
CREATE INDEX IF NOT EXISTS ix_medicines_user_type_active ON medicines(user_id, item_type, is_active);
CREATE INDEX IF NOT EXISTS ix_wearable_devices_user_active ON wearable_devices(user_id, is_active);
CREATE INDEX IF NOT EXISTS ix_wearable_devices_user_type_active ON wearable_devices(user_id, device_type, is_active);
CREATE INDEX IF NOT EXISTS ix_dose_logs_medicine_time ON dose_logs(medicine_id, scheduled_time);
CREATE INDEX IF NOT EXISTS ix_sleep_records_user_date ON sleep_records(user_id, sleep_date);
CREATE INDEX IF NOT EXISTS ix_activity_logs_user_date ON activity_logs(user_id, activity_date);

CREATE TABLE IF NOT EXISTS health_shield_status (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    total_consistency_points INTEGER NOT NULL DEFAULT 0,
    current_level INTEGER NOT NULL DEFAULT 1,
    consecutive_failed_days INTEGER NOT NULL DEFAULT 0,
    last_calculated_date DATE,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_health_shield_status_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT ux_health_shield_status_user UNIQUE (user_id),
    CONSTRAINT ck_health_shield_status_points CHECK (total_consistency_points >= 0),
    CONSTRAINT ck_health_shield_status_level CHECK (current_level >= 1),
    CONSTRAINT ck_health_shield_status_failed CHECK (consecutive_failed_days >= 0)
);

CREATE TABLE IF NOT EXISTS health_shield_daily_points (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    calculation_date DATE NOT NULL,
    supplements_points INTEGER NOT NULL DEFAULT 0,
    sleep_points INTEGER NOT NULL DEFAULT 0,
    activity_points INTEGER NOT NULL DEFAULT 0,
    wellbeing_points INTEGER NOT NULL DEFAULT 0,
    symptoms_points INTEGER NOT NULL DEFAULT 0,
    routine_stability_points INTEGER NOT NULL DEFAULT 0,
    penalty_points INTEGER NOT NULL DEFAULT 0,
    total_daily_points INTEGER NOT NULL DEFAULT 0,
    completed_habits_count INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_health_shield_daily_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT ux_health_shield_daily_user_date UNIQUE (user_id, calculation_date),
    CONSTRAINT ck_health_shield_daily_habits CHECK (completed_habits_count >= 0)
);

CREATE INDEX IF NOT EXISTS ix_health_shield_status_user_id ON health_shield_status(user_id);
CREATE INDEX IF NOT EXISTS ix_health_shield_daily_user_date ON health_shield_daily_points(user_id, calculation_date);

-- Source: V101__create_sport_activities_table.sql

-- Add missing table expected by SportActivity entity/service.
-- Older schema versions only had activity_logs.

CREATE TABLE IF NOT EXISTS sport_activities (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    activity_type VARCHAR(100) NOT NULL,
    activity_date VARCHAR(20) NOT NULL,
    duration INTEGER,
    distance DOUBLE PRECISION,
    calories_burned INTEGER,
    intensity VARCHAR(50),
    average_heart_rate INTEGER,
    notes TEXT,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_sport_activities_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS ix_sport_activities_user_date
    ON sport_activities(user_id, activity_date);



-- Source: V102__create_detective_insights_table.sql

-- Create detective_insights table for storing AI-generated health insights

CREATE TABLE IF NOT EXISTS detective_insights (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    badge VARCHAR(255) NOT NULL,
    title VARCHAR(255) NOT NULL,
    description TEXT NOT NULL,
    finding TEXT NOT NULL,
    correlations TEXT,
    time_range VARCHAR(50) NOT NULL DEFAULT 'WEEK',
    generated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT fk_detective_insights_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT ck_time_range CHECK (time_range IN ('WEEK', 'MONTH', 'ALL_TIME'))
);

-- Create index for efficient queries
CREATE INDEX idx_detective_insights_user_id ON detective_insights(user_id);
CREATE INDEX idx_detective_insights_generated_at ON detective_insights(generated_at);
CREATE INDEX idx_detective_insights_user_time_range ON detective_insights(user_id, time_range, generated_at DESC);


-- Source: V103__add_google_auth_fields.sql

ALTER TABLE users
    ADD COLUMN IF NOT EXISTS auth_provider VARCHAR(32) NOT NULL DEFAULT 'LOCAL';

ALTER TABLE users
    ADD COLUMN IF NOT EXISTS google_sub VARCHAR(255);

ALTER TABLE users
    ALTER COLUMN password_hash DROP NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS ux_users_google_sub
    ON users(google_sub)
    WHERE google_sub IS NOT NULL;


-- Source: V104__add_steps_to_sport_activities.sql

ALTER TABLE sport_activities ADD COLUMN IF NOT EXISTS steps INTEGER;


-- Source: V105__add_measured_at_to_health_entries.sql

ALTER TABLE health_entries
    ADD COLUMN IF NOT EXISTS measured_at TIMESTAMP NULL;


-- Source: V108__add_medicine_reminder_times.sql

-- Store per-medicine daily reminder times as a comma-separated list of HH:mm
-- values (e.g. '08:00,20:00'). NULL/empty means no reminders configured.
ALTER TABLE medicines ADD COLUMN reminder_times TEXT;


-- Source: V109__add_weekly_report_opt_in.sql

-- Opt-in flag for the scheduled weekly AI health-report email.
ALTER TABLE users ADD COLUMN weekly_report_enabled BOOLEAN NOT NULL DEFAULT FALSE;


-- Source: V110__create_friendships.sql

-- Friendships power the gamification leaderboard (compare streaks + Health Shield
-- points between friends). Only the social connection and its status are stored
-- here — no health data is ever shared through a friendship.
CREATE TABLE IF NOT EXISTS friendships (
    id BIGSERIAL PRIMARY KEY,
    requester_id BIGINT NOT NULL REFERENCES users(id),
    addressee_id BIGINT NOT NULL REFERENCES users(id),
    status VARCHAR(20) NOT NULL DEFAULT 'PENDING',
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_friendship_pair UNIQUE (requester_id, addressee_id),
    CONSTRAINT chk_friendship_not_self CHECK (requester_id <> addressee_id)
);

CREATE INDEX IF NOT EXISTS idx_friendship_requester ON friendships(requester_id);
CREATE INDEX IF NOT EXISTS idx_friendship_addressee ON friendships(addressee_id);


-- Source: V111__create_health_alerts_table.sql

CREATE TABLE IF NOT EXISTS health_alerts (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    title VARCHAR(255) NOT NULL,
    description VARCHAR(255) NOT NULL,
    alert_type VARCHAR(50) NOT NULL DEFAULT 'INFO',
    severity VARCHAR(50) NOT NULL DEFAULT 'LOW',
    trigger_reason VARCHAR(255),
    is_read BOOLEAN NOT NULL DEFAULT FALSE,
    action_required VARCHAR(255),
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    acknowledged_at TIMESTAMP,

    CONSTRAINT fk_health_alerts_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    CONSTRAINT ck_health_alert_type CHECK (
        alert_type IN (
            'UNUSUAL_TREND',
            'ABNORMAL_VALUE',
            'MEDICATION_REMINDER',
            'DOCTOR_VISIT_NEEDED',
            'HIGH_RISK_DETECTED',
            'INFO'
        )
    ),
    CONSTRAINT ck_health_alert_severity CHECK (severity IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL'))
);

CREATE INDEX IF NOT EXISTS ix_health_alerts_user_created ON health_alerts(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS ix_health_alerts_user_read ON health_alerts(user_id, is_read);
