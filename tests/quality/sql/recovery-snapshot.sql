-- Only numeric :owner_id is substituted by the runner. No password hashes or JWTs.
SELECT json_build_object(
  'users', COALESCE((SELECT json_agg(u ORDER BY u.id) FROM
    (SELECT id, email, first_name, last_name, date_of_birth, user_type, is_active,
            created_at, updated_at FROM users WHERE id=:owner_id) u), '[]'::json),
  'medicines', COALESCE((SELECT json_agg(m ORDER BY m.id) FROM
    (SELECT * FROM medicines WHERE user_id=:owner_id) m), '[]'::json),
  'doses', COALESCE((SELECT json_agg(d ORDER BY d.id) FROM
    (SELECT d.* FROM dose_logs d JOIN medicines m ON m.id=d.medicine_id
     WHERE m.user_id=:owner_id) d), '[]'::json)
);
