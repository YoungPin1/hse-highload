-- PostgreSQL. Параметры :tenant и :actor сервис получает из проверенного запроса.

CREATE TABLE members (
    tenant_id uuid NOT NULL, user_id uuid NOT NULL,
    roles text[] NOT NULL DEFAULT '{}', groups_ text[] NOT NULL DEFAULT '{}', PRIMARY KEY (tenant_id, user_id)
);
CREATE TABLE grants_by_resource (
    tenant_id uuid NOT NULL, resource_type text NOT NULL, resource_id uuid NOT NULL,
    user_id uuid NOT NULL, can_edit boolean NOT NULL DEFAULT false,
    PRIMARY KEY (tenant_id, resource_type, resource_id, user_id),
    FOREIGN KEY (tenant_id, user_id) REFERENCES members
);
CREATE TABLE group_readers (
    tenant_id uuid NOT NULL, resource_type text NOT NULL, resource_id uuid NOT NULL,
    group_name text NOT NULL, PRIMARY KEY (tenant_id,resource_type,resource_id,group_name)
);
CREATE TABLE organization_defaults (
    tenant_id uuid PRIMARY KEY, policy jsonb NOT NULL,
    monthly_token_limit bigint NOT NULL CHECK (monthly_token_limit>0)
);
CREATE TABLE agents (
    tenant_id uuid NOT NULL, id uuid NOT NULL, version_id uuid NOT NULL,
    config jsonb NOT NULL, PRIMARY KEY (tenant_id,id)
);
CREATE TABLE agent_versions (
    tenant_id uuid NOT NULL, version_id uuid NOT NULL, agent_id uuid NOT NULL, config jsonb NOT NULL,
    PRIMARY KEY (tenant_id,version_id), FOREIGN KEY (tenant_id,agent_id) REFERENCES agents
);
CREATE TABLE bases (tenant_id uuid NOT NULL, id uuid NOT NULL, title text NOT NULL,
    PRIMARY KEY (tenant_id,id));
CREATE TABLE threads (
    last_event_cursor bigint NOT NULL DEFAULT 0,
    tenant_id uuid NOT NULL, id uuid NOT NULL, owner_id uuid NOT NULL, agent_id uuid NOT NULL,
    PRIMARY KEY (tenant_id,id), FOREIGN KEY (tenant_id,owner_id) REFERENCES members,
    FOREIGN KEY (tenant_id,agent_id) REFERENCES agents
);
CREATE TABLE messages (
    tenant_id uuid NOT NULL, thread_id uuid NOT NULL, seq bigint NOT NULL,
    event_id uuid NOT NULL DEFAULT gen_random_uuid(), request_id uuid NOT NULL, trace_id text,
    role text NOT NULL CHECK (role IN ('user','assistant')), event_type text NOT NULL,
    body jsonb NOT NULL, saved_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id,thread_id,seq), UNIQUE (tenant_id,event_id),
    UNIQUE (tenant_id,thread_id,request_id,role), FOREIGN KEY (tenant_id,thread_id) REFERENCES threads,
    CHECK ((role='user' AND event_type='user_input') OR (role='assistant' AND event_type IN
        ('agent_completed','agent_failed','agent_blocked','agent_cancelled')))
);
CREATE INDEX messages_retention ON messages(saved_at);
CREATE TABLE requests (
    tenant_id uuid NOT NULL, actor_id uuid NOT NULL, operation text NOT NULL, key text NOT NULL,
    body_hash text NOT NULL, target_id uuid NOT NULL,
    PRIMARY KEY (tenant_id,actor_id,operation,key)
);
CREATE TABLE executions (
    tenant_id uuid NOT NULL, id uuid NOT NULL, actor_id uuid NOT NULL, agent_id uuid NOT NULL,
    kind text NOT NULL CHECK (kind IN ('task','chat','evaluation')),
    agent_config jsonb NOT NULL, inputs jsonb NOT NULL, chat_token uuid, chat_lease_until timestamptz,
    cancel_event_id uuid,
    state text NOT NULL DEFAULT 'queued',
    result jsonb, terminal_sequence bigint, revision bigint NOT NULL DEFAULT 0, created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id,id), FOREIGN KEY (tenant_id,actor_id) REFERENCES members,
    FOREIGN KEY (tenant_id,agent_id) REFERENCES agents
);
CREATE INDEX executions_by_owner_time ON executions(tenant_id,actor_id,created_at DESC,id DESC);
CREATE TABLE usage_outbox (
    tenant_id uuid NOT NULL, request_id uuid NOT NULL, agent_id uuid NOT NULL,
    month_start date NOT NULL CHECK (EXTRACT(DAY FROM month_start)=1),
    reserved_tokens integer NOT NULL CHECK (reserved_tokens>0), input_tokens integer NOT NULL CHECK (input_tokens>=0),
    output_tokens integer NOT NULL CHECK (output_tokens>=0), created_at timestamptz NOT NULL DEFAULT now(),
    published_at timestamptz, applied_at timestamptz,
    PRIMARY KEY (tenant_id,request_id), FOREIGN KEY (tenant_id,agent_id) REFERENCES agents
);
CREATE INDEX usage_pending ON usage_outbox(created_at,request_id) WHERE published_at IS NULL;
CREATE TABLE usage_apply_gate (
    tenant_id uuid PRIMARY KEY, request_id uuid NOT NULL,
    FOREIGN KEY (tenant_id,request_id) REFERENCES usage_outbox
);
CREATE TABLE tool_steps (
    tenant_id uuid NOT NULL, task_id uuid NOT NULL, step_id text NOT NULL,
    args_hash text NOT NULL, state text NOT NULL, receipt jsonb,
    hitl_request_id uuid UNIQUE, decision text CHECK (decision IN ('approve','reject')), resolved_at timestamptz,
    CHECK ((decision IS NULL)=(resolved_at IS NULL)),
    CHECK (state<>'awaiting' OR hitl_request_id IS NOT NULL),
    PRIMARY KEY (tenant_id,task_id,step_id), FOREIGN KEY (tenant_id,task_id) REFERENCES executions
);
CREATE UNIQUE INDEX one_pending_tool_step ON tool_steps(tenant_id,task_id) WHERE state='awaiting';
CREATE TABLE automations (
    tenant_id uuid NOT NULL, id uuid NOT NULL, owner_id uuid NOT NULL, agent_id uuid NOT NULL,
    enabled boolean NOT NULL, next_fire timestamptz, period_s integer CHECK (period_s>0),
    event_type text, config jsonb NOT NULL, PRIMARY KEY (tenant_id,id),
    FOREIGN KEY (tenant_id,agent_id) REFERENCES agents, FOREIGN KEY (tenant_id,owner_id) REFERENCES members
);
CREATE INDEX automations_due ON automations(next_fire) WHERE enabled AND next_fire IS NOT NULL;
CREATE TABLE documents (
    tenant_id uuid NOT NULL, id uuid NOT NULL, base_id uuid NOT NULL,
    wanted_version uuid, active_version uuid, deleted_at timestamptz, purge_id uuid,
    PRIMARY KEY (tenant_id,id), FOREIGN KEY (tenant_id,base_id) REFERENCES bases
);
CREATE TABLE originals (
    tenant_id uuid NOT NULL, document_id uuid NOT NULL, version_id uuid NOT NULL,
    object_id uuid NOT NULL, sha256 text NOT NULL, state text NOT NULL, work_id uuid NOT NULL,
    replaces_version uuid,
    batch_id uuid, batch_size integer, received_at timestamptz NOT NULL DEFAULT now(), published_at timestamptz,
    PRIMARY KEY (tenant_id,document_id,version_id), UNIQUE (tenant_id,object_id),
    FOREIGN KEY (tenant_id,document_id) REFERENCES documents
);
CREATE INDEX documents_in_base ON documents(tenant_id,base_id) WHERE deleted_at IS NULL;
CREATE TABLE storage_quotas (
    tenant_id uuid PRIMARY KEY, quota_bytes bigint NOT NULL, charged_bytes bigint NOT NULL DEFAULT 0,
    CHECK (charged_bytes>=0 AND charged_bytes<=quota_bytes)
);
CREATE TABLE storage_reservations (
    tenant_id uuid NOT NULL, category text NOT NULL, object_id uuid NOT NULL, sha256 text NOT NULL,
    size_bytes bigint NOT NULL CHECK (size_bytes>=0),
    PRIMARY KEY (tenant_id,category,object_id), FOREIGN KEY (tenant_id) REFERENCES storage_quotas
);
CREATE TABLE files (
    tenant_id uuid NOT NULL, id uuid NOT NULL, owner_id uuid NOT NULL, task_id uuid,
    usage text NOT NULL CHECK (usage IN ('temporary','personal','shared')),
    object_key text NOT NULL, sha256 text NOT NULL, state text NOT NULL, expires_at timestamptz,
    PRIMARY KEY (tenant_id,id), UNIQUE (tenant_id,object_key),
    FOREIGN KEY (tenant_id,owner_id) REFERENCES members, FOREIGN KEY (tenant_id,task_id) REFERENCES executions
);
CREATE INDEX files_cleanup ON files(expires_at) WHERE state <> 'removed';
CREATE TABLE evaluation_examples (
    tenant_id uuid NOT NULL, evaluation_id uuid NOT NULL, example_id text NOT NULL,
    passed boolean, explanation text NOT NULL, answer text,
    CHECK (passed IS NULL OR answer IS NOT NULL),
    prompt text NOT NULL, reference_answer text NOT NULL,
    example_index smallint NOT NULL CHECK (example_index BETWEEN 0 AND 999),
    PRIMARY KEY (tenant_id,evaluation_id,example_id), UNIQUE (tenant_id,evaluation_id,example_index),
    FOREIGN KEY (tenant_id,evaluation_id) REFERENCES executions
);
CREATE TABLE work_items (
    tenant_id uuid NOT NULL, id uuid NOT NULL, kind text NOT NULL
        CHECK (kind IN ('task','document','purge','evaluation')),
    dispatch_id uuid, payload jsonb NOT NULL, state text NOT NULL DEFAULT 'ready',
    lease_until timestamptz, lease_token uuid,
    error_detail text, PRIMARY KEY (tenant_id,id)
);
CREATE INDEX work_by_automation ON work_items(tenant_id,(jsonb_extract_path_text(payload,'automation_id')),id)
    WHERE kind='task';
CREATE TABLE dispatch_outbox (
    tenant_id uuid NOT NULL, event_id uuid NOT NULL, work_id uuid NOT NULL,
    kind text NOT NULL CHECK (kind IN ('task','document','purge','evaluation','chat','control')),
    payload jsonb NOT NULL, next_attempt timestamptz NOT NULL DEFAULT now()+interval '1 minute',
    PRIMARY KEY(tenant_id,event_id)
);
CREATE INDEX dispatch_retry ON dispatch_outbox(next_attempt);

CREATE FUNCTION may_use(t uuid, actor uuid, kind text, obj uuid, edit boolean DEFAULT false)
RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
        SELECT 1 FROM members m
        WHERE m.tenant_id=t AND m.user_id=actor AND (
            'admin'=ANY(m.roles) OR EXISTS (
                SELECT 1 FROM grants_by_resource g WHERE g.tenant_id=t AND g.user_id=actor
                  AND g.resource_type=kind AND g.resource_id=obj AND (NOT edit OR g.can_edit)
            ) OR (NOT edit AND EXISTS (
                SELECT 1 FROM group_readers r WHERE r.tenant_id=t AND r.resource_type=kind
                  AND r.resource_id=obj AND r.group_name=ANY(m.groups_)
            ))
        )
    );
$$;
CREATE FUNCTION has_role(t uuid, actor uuid, needed text) RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT EXISTS (SELECT 1 FROM members WHERE tenant_id=t AND user_id=actor
        AND (needed=ANY(roles) OR 'admin'=ANY(roles)));
$$;

-- Запросы. У каждого блока указаны связи из CONTRACTS. Общие запросы входят в транзакцию вызывающей операции.
-- Сервис продолжает запись только при успешной проверке прав, ключа и состояния. При конфликте откатывает транзакцию.

-- Ключ повтора (2a, 2d, 2f, 2j, 2l, 18). Только новая запись запускает работу.
INSERT INTO requests VALUES (:tenant, :actor, :operation, :key, :body_hash, :id)
ON CONFLICT DO NOTHING RETURNING target_id;
SELECT target_id, body_hash FROM requests
WHERE tenant_id=:tenant AND actor_id=:actor AND operation=:operation AND key=:key;

-- Запуск (2a, 2d, 2j, 2l, 18). В inputs входят ID диалога или параметры теста. Снимок версии сохраняем при приёме.
-- Для запуска по событию или расписанию ID диалога совпадает с ID задачи. Для тестового чата сверяем пользователя и версию прогона.
SELECT agent_config FROM executions WHERE tenant_id=:tenant AND id=:evaluation AND kind='evaluation' AND state='running'
  AND agent_id=:agent AND inputs->>'test_actor_id'=:actor::text AND agent_config->>'version_id'=:pinned_version::text;
INSERT INTO executions (tenant_id, id, actor_id, agent_id, kind, agent_config, inputs)
SELECT :tenant, :id, :actor, a.id, :kind, jsonb_build_object('version_id', v.version_id, 'config', v.config), :inputs
FROM agents a JOIN agent_versions v ON v.tenant_id=a.tenant_id AND v.agent_id=a.id
WHERE a.tenant_id=:tenant AND a.id=:agent AND v.version_id=COALESCE(:pinned_version, a.version_id)
  AND may_use(:tenant, :actor, 'agent', a.id) RETURNING id;

-- Команда (2a, 2c, 2d, 2f, 2g, 2j, 2l, 18). Для фоновой работы создаём work_items.
-- Команду для JetStream сохраняем вместе с изменением состояния, публикуем после COMMIT.
INSERT INTO work_items (tenant_id, id, kind, payload) VALUES (:tenant, :id, :kind, :payload);
INSERT INTO dispatch_outbox (tenant_id, event_id, work_id, kind, payload)
VALUES (:tenant, :event_id, :id, :kind, :payload) ON CONFLICT DO NOTHING;

-- История (2d, 3f). Номер события выдаёт строка диалога под блокировкой.
WITH cursor AS (
    UPDATE threads SET last_event_cursor=last_event_cursor+1 WHERE tenant_id=:tenant AND id=:thread
    RETURNING last_event_cursor
)
INSERT INTO messages (tenant_id, thread_id, seq, request_id, trace_id, role, event_type, body)
SELECT :tenant, :thread, last_event_cursor, :id, :trace_id, :role, :event_type, :body FROM cursor
ON CONFLICT (tenant_id, thread_id, request_id, role) DO NOTHING;

-- Резерв места (2n, 3g). Под блокировкой организации сверяем размер и хеш существующего резерва.
SELECT quota_bytes, charged_bytes FROM storage_quotas WHERE tenant_id=:tenant FOR UPDATE;
SELECT size_bytes, sha256 FROM storage_reservations WHERE tenant_id=:tenant AND category=:category AND object_id=:object_id;
WITH added AS (
    INSERT INTO storage_reservations (tenant_id, category, object_id, sha256, size_bytes)
    VALUES (:tenant, :category, :object_id, :sha256, :bytes) ON CONFLICT DO NOTHING RETURNING size_bytes
)
UPDATE storage_quotas SET charged_bytes=charged_bytes+added.size_bytes FROM added WHERE tenant_id=:tenant;
-- После удаления объекта (3b, 3i).
WITH freed AS (
    DELETE FROM storage_reservations WHERE tenant_id=:tenant AND category=:category AND object_id=ANY(:removed_ids)
    RETURNING size_bytes
)
UPDATE storage_quotas SET charged_bytes=charged_bytes-COALESCE((SELECT sum(size_bytes) FROM freed),0) WHERE tenant_id=:tenant;

-- 2a acceptTask / 2d acceptChat. После проверки ключа открываем диалог, записываем запуск и команду.
-- В чате добавляем вход в историю. Повтор возвращает тот же запуск. Новый диалог принадлежит автору.
INSERT INTO threads (tenant_id, id, owner_id, agent_id) VALUES (:tenant, :thread, :actor, :agent)
ON CONFLICT DO NOTHING;
SELECT id FROM threads WHERE tenant_id=:tenant AND id=:thread AND owner_id=:actor AND agent_id=:agent FOR SHARE;

-- 2b readTask. Состояние запуска, результат и ожидающее согласование.
SELECT e.id, e.state, e.result, e.revision, s.hitl_request_id, s.receipt FROM executions e
LEFT JOIN tool_steps s ON (s.tenant_id,s.task_id)=(e.tenant_id,e.id) AND s.state='awaiting'
WHERE e.tenant_id=:tenant AND e.id=:id AND (e.actor_id=:actor OR may_use(:tenant,:actor,'task',e.id));
SELECT w.state, w.error_detail FROM work_items w JOIN documents d ON d.id=(w.payload->>'document_id')::uuid
  AND d.tenant_id=w.tenant_id WHERE w.tenant_id=:tenant AND w.id=:id AND may_use(:tenant,:actor,'base',d.base_id);
SELECT e.id,e.state,e.result FROM executions e JOIN work_items w ON (w.tenant_id,w.id)=(e.tenant_id,e.id)
WHERE e.tenant_id=:tenant AND e.actor_id=:actor AND w.kind='task' AND jsonb_extract_path_text(w.payload,'automation_id')=:automation
  AND (:before_time::timestamptz IS NULL OR (e.created_at,e.id)<(:before_time,:before_id))
ORDER BY e.created_at DESC,e.id DESC LIMIT :page_size;

-- 2c changeTask. Проверяем владельца и блокируем запуск. Выбираем отмену либо решение по шагу.
SELECT e.id,e.state,e.cancel_event_id FROM executions e WHERE e.tenant_id=:tenant AND e.actor_id=:actor AND e.kind='task'
  AND (e.inputs->>'thread_id')::uuid=:thread AND (e.id=:input_id OR EXISTS (SELECT 1 FROM tool_steps s
    WHERE (s.tenant_id,s.task_id)=(e.tenant_id,e.id) AND s.hitl_request_id=:request_id)) FOR UPDATE;
-- При первой отмене сохраняем один ID команды. Завершённая задача сохраняет результат.
UPDATE executions SET cancel_event_id=:event_id, revision=revision+1,
  state=CASE WHEN state IN ('queued','running','awaiting') THEN 'cancelled' ELSE state END
WHERE tenant_id=:tenant AND id=:id AND cancel_event_id IS NULL RETURNING cancel_event_id;
UPDATE tool_steps SET state='cancelled' WHERE tenant_id=:tenant AND task_id=:id AND state='awaiting';
-- Для согласования берём ID задачи из запроса выше. Успешная запись решения возобновляет ожидающий шаг.
UPDATE tool_steps SET decision=:decision, resolved_at=now(),
  state=CASE :decision WHEN 'approve' THEN 'approved' ELSE 'rejected' END
WHERE tenant_id=:tenant AND task_id=:id AND hitl_request_id=:request_id AND state='awaiting' RETURNING step_id;
UPDATE executions SET state='queued',revision=revision+1 WHERE tenant_id=:tenant AND id=:id AND state='awaiting';
-- После выбранного действия: ready для согласования, done для отменённой работы. Затем сохраняем команду.
UPDATE work_items SET state=:work_state, dispatch_id=:event_id, lease_token=NULL, lease_until=NULL
WHERE tenant_id=:tenant AND id=:id;

-- 2e readHistory. API проверяет владельца или роль session_reader для просмотра истории организации.
SELECT owner_id, has_role(:tenant,:actor,'session_reader') AS project_reader FROM threads WHERE tenant_id=:tenant AND id=:thread;
WITH visible AS (
    SELECT * FROM messages WHERE tenant_id=:tenant AND thread_id=:thread AND saved_at>now()-interval '90 days'
), filtered AS (
    SELECT * FROM visible WHERE (:event_type::text IS NULL OR event_type=:event_type)
      AND (:trace_id::text IS NULL OR trace_id=:trace_id) AND (:query::text IS NULL OR body::text ILIKE '%'||:query||'%')
)
SELECT (SELECT count(*) FROM visible) AS total_all, (SELECT count(*) FROM filtered) AS total,
  (SELECT jsonb_agg(to_jsonb(page) ORDER BY CASE WHEN :sort='asc' THEN seq END,seq DESC) FROM
     (SELECT * FROM filtered ORDER BY CASE WHEN :sort='asc' THEN seq END,seq DESC LIMIT :limit OFFSET :offset) AS page) AS items;

-- 2f stageDocument. Блокируем базу с правом записи. Та же версия и сумма возвращают прежнее задание.
SELECT id FROM bases WHERE tenant_id=:tenant AND id=:base AND may_use(:tenant,:actor,'base',id,true) FOR UPDATE;
SELECT sha256, work_id FROM originals WHERE tenant_id=:tenant AND document_id=:doc AND version_id=:version;
INSERT INTO documents (tenant_id,id,base_id,wanted_version) VALUES (:tenant,:doc,:base,:version)
ON CONFLICT (tenant_id,id) DO UPDATE SET wanted_version=EXCLUDED.wanted_version
WHERE documents.base_id=:base AND documents.deleted_at IS NULL RETURNING id;
INSERT INTO originals (tenant_id,document_id,version_id,object_id,sha256,state,work_id,batch_id,batch_size)
VALUES (:tenant,:doc,:version,:object_id,:sha256,'queued',:id,:batch_id,:batch_size);

-- 2g hideDocument. Добавляем команду очистки только при первом удалении.
UPDATE documents SET active_version=NULL, wanted_version=NULL, deleted_at=now(), purge_id=:id
WHERE tenant_id=:tenant AND id=:doc AND base_id=:base AND deleted_at IS NULL AND may_use(:tenant,:actor,'base',base_id,true)
RETURNING id;

-- 2h saveBase. Сохраняем название и права. Тот же блок записи прав используем в 2k для агента.
INSERT INTO bases SELECT :tenant,:id,:title WHERE has_role(:tenant,:actor,'editor')
ON CONFLICT (tenant_id,id) DO UPDATE SET title=EXCLUDED.title WHERE may_use(:tenant,:actor,'base',:id,true) RETURNING id;
INSERT INTO grants_by_resource VALUES (:tenant,:resource_type,:id,:actor,true) ON CONFLICT DO NOTHING;
DELETE FROM group_readers WHERE tenant_id=:tenant AND resource_type=:resource_type AND resource_id=:id;
INSERT INTO group_readers SELECT DISTINCT :tenant::uuid,:resource_type::text,:id::uuid,name FROM unnest(:groups::text[]) AS g(name);

-- 2i saveAutomation. Повтор тех же настроек сохраняет время ближайшего запуска.
INSERT INTO automations SELECT :tenant,:id,:actor,:agent,:enabled,:next_fire,:period_s,:event_type,:config
WHERE may_use(:tenant,:actor,'agent',:agent)
ON CONFLICT (tenant_id,id) DO UPDATE SET agent_id=EXCLUDED.agent_id, enabled=EXCLUDED.enabled,
  next_fire=CASE WHEN automations.config=EXCLUDED.config THEN automations.next_fire ELSE EXCLUDED.next_fire END,
  period_s=EXCLUDED.period_s, event_type=EXCLUDED.event_type, config=EXCLUDED.config WHERE automations.owner_id=:actor;

-- 2j acceptEvent. Для действующего правила используем ключ (автоматизация, ID события), затем записываем запуск и команду.
SELECT agent_id, config FROM automations WHERE tenant_id=:tenant AND id=:automation AND owner_id=:actor
  AND enabled AND event_type=:event_type FOR SHARE;

-- 2k saveAgent. Автор меняет свои настройки. Политику, права и лимит меняет администратор.
SELECT o.policy,o.monthly_token_limit,a.config,has_role(:tenant,:actor,'admin') AS admin
FROM organization_defaults o LEFT JOIN agents a ON a.tenant_id=o.tenant_id AND a.id=:id WHERE o.tenant_id=:tenant FOR UPDATE OF o;
INSERT INTO agents SELECT :tenant,:id,:version,:config WHERE has_role(:tenant,:actor,'author')
ON CONFLICT (tenant_id,id) DO UPDATE SET version_id=CASE WHEN agents.config=EXCLUDED.config THEN agents.version_id ELSE EXCLUDED.version_id END,
  config=EXCLUDED.config WHERE may_use(:tenant,:actor,'agent',:id,true) RETURNING version_id;
INSERT INTO agent_versions SELECT tenant_id,version_id,id,config FROM agents WHERE tenant_id=:tenant AND id=:id ON CONFLICT DO NOTHING;

-- 2l acceptEvaluation. Проверяем доступ тестового пользователя к версии. В запуске сохраняем ключ набора S3 и его хеш.
SELECT agent_id FROM agent_versions WHERE tenant_id=:tenant AND version_id=:version AND may_use(:tenant,:test_actor,'agent',agent_id);

-- 2m readEvaluation. Сводка по прогонам и строки для выгрузки.
SELECT e.id, e.state, e.inputs, count(x.example_id) AS scored, count(*) FILTER (WHERE x.passed) AS passed
FROM executions e LEFT JOIN evaluation_examples x ON (x.tenant_id,x.evaluation_id)=(e.tenant_id,e.id)
WHERE e.tenant_id=:tenant AND e.id=ANY(:ids) AND e.kind='evaluation' AND (e.actor_id=:actor OR may_use(:tenant,:actor,'evaluation',e.id))
GROUP BY e.tenant_id,e.id;
SELECT example_id, prompt, reference_answer, answer, passed, explanation FROM evaluation_examples
WHERE tenant_id=:tenant AND evaluation_id=:authorized_id ORDER BY example_index LIMIT :limit OFFSET :offset;

-- 2n authorizeFile. Для исходника проверяем право записи в базу. Для вложения проверяем владельца задачи.
SELECT may_use(:tenant,:actor,'base',:base,true) AND NOT EXISTS (SELECT 1 FROM documents
    WHERE tenant_id=:tenant AND id=:doc AND (base_id<>:base OR deleted_at IS NOT NULL)) AS can_upload_original;
-- Для загрузки создаём запись и резервируем место. Скачивать можно только ready. После PUT подтверждаем файл.
INSERT INTO files (tenant_id,id,owner_id,task_id,usage,object_key,sha256,state,expires_at)
SELECT :tenant,:file,:actor,:task,:usage,:object_key,:sha256,'staged',CASE WHEN :usage='temporary' THEN now()+interval '30 days' END
WHERE :task::uuid IS NULL OR EXISTS (SELECT 1 FROM executions WHERE tenant_id=:tenant AND id=:task AND actor_id=:actor)
ON CONFLICT DO NOTHING;
SELECT owner_id, sha256, object_key, state FROM files WHERE tenant_id=:tenant AND id=:file
  AND (owner_id=:actor OR may_use(:tenant,:actor,'file',id,:edit)) AND (expires_at IS NULL OR expires_at>now())
  AND (state='ready' OR (:edit AND state='staged'));
UPDATE files SET state='ready' WHERE tenant_id=:tenant AND id=:file AND owner_id=:actor AND sha256=:sha256 AND state='staged';

-- 2o retireFile. После отзыва доступа ключ попадает в очистку.
UPDATE files SET state='deleting' WHERE tenant_id=:tenant AND id=:file AND state IN ('staged','ready')
  AND (owner_id=:actor OR may_use(:tenant,:actor,'file',id,true));

-- 3a / 21a claimWork. По ID команды занимаем работу или читаем состояние прежней попытки.
SELECT state FROM executions WHERE tenant_id=:tenant AND id=:id FOR UPDATE;
UPDATE work_items SET state='leased', lease_token=:token, lease_until=now()+:lease::interval
WHERE tenant_id=:tenant AND id=:id AND COALESCE(dispatch_id,id)=:event_id
  AND (state='ready' OR (state='leased' AND lease_until<=now())) RETURNING kind,payload;
SELECT state, lease_token, lease_until FROM work_items WHERE tenant_id=:tenant AND id=:id FOR UPDATE;
UPDATE executions e SET state='running',revision=revision+1 WHERE tenant_id=:tenant AND id=:id AND state='queued'
  AND EXISTS (SELECT 1 FROM work_items w WHERE (w.tenant_id,w.id)=(e.tenant_id,e.id) AND w.state='leased' AND w.lease_token=:token);
UPDATE work_items SET lease_until=now()+:lease::interval WHERE tenant_id=:tenant AND id=:id AND state='leased'
  AND lease_token=:token AND lease_until>now() AND :renew;
DELETE FROM dispatch_outbox WHERE tenant_id=:tenant AND event_id=:event_id AND work_id=:id;

-- 3b / 21d finishWork. Оценку завершаем после записи всех примеров. ACK отправляем после COMMIT.
SELECT state FROM executions WHERE tenant_id=:tenant AND id=:id FOR UPDATE;
WITH finished AS (
UPDATE work_items w SET state='done', lease_token=NULL, lease_until=NULL, error_detail=:error_detail
WHERE tenant_id=:tenant AND id=:id AND state='leased' AND lease_token=:token AND lease_until>now()
  AND (kind<>'evaluation' OR :final_state<>'completed' OR
      (SELECT count(*) FROM evaluation_examples WHERE tenant_id=:tenant AND evaluation_id=:id)=
      (SELECT (inputs->>'example_count')::int FROM executions WHERE tenant_id=:tenant AND id=:id))
RETURNING tenant_id,id
)
UPDATE executions e SET state=CASE WHEN kind='evaluation' AND :final_state='completed' AND EXISTS
  (SELECT 1 FROM evaluation_examples x WHERE x.tenant_id=e.tenant_id AND x.evaluation_id=e.id AND x.passed IS NULL)
  THEN 'failed' ELSE :final_state END, result=:result, revision=revision+1 FROM finished f
WHERE (e.tenant_id,e.id)=(f.tenant_id,f.id) AND e.state='running';
SELECT w.state,e.result FROM work_items w LEFT JOIN executions e USING (tenant_id,id) WHERE w.tenant_id=:tenant AND w.id=:id;

-- 3d readContext. При получении команды чата удаляем её из outbox. В чате один исполнитель начинает генерацию. Повтор с тем же токеном продлевает аренду.
DELETE FROM dispatch_outbox WHERE tenant_id=:tenant AND work_id=:id AND event_id=:event_id AND kind='chat';
UPDATE executions SET state='running',chat_token=:token,chat_lease_until=now()+:lease::interval
WHERE tenant_id=:tenant AND id=:id AND kind='chat' AND (state='queued' OR
  (state='running' AND chat_token=:token AND chat_lease_until>now())) RETURNING id;
SELECT e.actor_id,e.agent_config,e.inputs,e.state,e.result,s.decision,s.args_hash FROM executions e
LEFT JOIN tool_steps s ON (s.tenant_id,s.task_id)=(e.tenant_id,e.id) AND s.hitl_request_id=:event_id
WHERE e.tenant_id=:tenant AND e.id=:id AND may_use(e.tenant_id,e.actor_id,'agent',e.agent_id)
  AND ((e.kind='chat' AND e.chat_token=:token AND e.chat_lease_until>now()) OR EXISTS (
      SELECT 1 FROM work_items w WHERE (w.tenant_id,w.id)=(e.tenant_id,e.id) AND w.state='leased' AND w.lease_token=:token AND w.lease_until>now()));
SELECT role, body FROM messages WHERE tenant_id=:tenant AND thread_id=:authorized_thread
  AND saved_at>now()-interval '90 days' ORDER BY seq DESC LIMIT 4;

SELECT id,object_key FROM files WHERE tenant_id=:tenant AND id=ANY(:input_ids) AND state='ready'
  AND (owner_id=:actor OR may_use(:tenant,:actor,'file',id)) AND (expires_at IS NULL OR expires_at>now());

-- 3f finishChat. При успешном UPDATE пишем итог в историю в той же транзакции.
-- Если аренда чата истекла, 3d закрывает запуск с ошибкой через тот же блок.
UPDATE executions SET state=:final_state, result=:reply, terminal_sequence=:seq, chat_lease_until=NULL
WHERE tenant_id=:tenant AND id=:id AND kind='chat' AND state='running' AND ((chat_token=:token AND chat_lease_until>now())
  OR (:final_state='failed' AND :worker_timeout AND chat_lease_until<=now())) RETURNING id;
SELECT state,result,terminal_sequence FROM executions WHERE tenant_id=:tenant AND id=:id AND kind='chat';

-- 3g checkpointTask. Сверяем аренду и записываем переход шага. Перед S3 резервируем место, после записи сохраняем файл (2n).
SELECT e.id FROM executions e WHERE e.tenant_id=:tenant AND e.id=:id AND e.state='running' AND
  ((e.kind='chat' AND e.chat_token=:token AND e.chat_lease_until>now()) OR EXISTS (SELECT 1 FROM work_items w
    WHERE (w.tenant_id,w.id)=(e.tenant_id,e.id) AND w.lease_token=:token AND w.lease_until>now() FOR UPDATE)) FOR UPDATE;
INSERT INTO tool_steps (tenant_id,task_id,step_id,args_hash,state,receipt,hitl_request_id)
VALUES (:tenant,:id,:step,:hash,:next_state,:receipt,:confirmation_id)
ON CONFLICT (tenant_id,task_id,step_id) DO UPDATE SET state=EXCLUDED.state, receipt=EXCLUDED.receipt,
  hitl_request_id=COALESCE(tool_steps.hitl_request_id,EXCLUDED.hitl_request_id)
WHERE tool_steps.args_hash=EXCLUDED.args_hash AND tool_steps.state=:expected_state
  AND tool_steps.state NOT IN ('cancelled','rejected') AND (EXCLUDED.state<>'awaiting' OR tool_steps.decision IS NULL) RETURNING state;
-- При запросе согласования приостанавливаем задачу и освобождаем аренду.
UPDATE executions SET state='awaiting' WHERE tenant_id=:tenant AND id=:id AND state='running';
UPDATE work_items SET state='paused',lease_token=NULL,lease_until=NULL WHERE tenant_id=:tenant AND id=:id AND lease_token=:token;

-- 3i sweepExpired. Повторяем неподтверждённые команды, удаляем историю старше 90 дней и закрытые файлы.
SELECT tenant_id,event_id,work_id,kind,payload FROM dispatch_outbox WHERE next_attempt<=now()
ORDER BY next_attempt LIMIT 32 FOR UPDATE SKIP LOCKED;
UPDATE dispatch_outbox SET next_attempt=now()+interval '1 minute' WHERE tenant_id=:tenant AND event_id=:event_id;
DELETE FROM messages WHERE (tenant_id,thread_id,seq) IN (SELECT tenant_id,thread_id,seq FROM messages
    WHERE saved_at<=now()-interval '90 days' ORDER BY saved_at LIMIT 5000);
UPDATE executions SET result=NULL,inputs='{}',agent_config='{}' WHERE (tenant_id,id) IN (SELECT tenant_id,id FROM executions
    WHERE kind='chat' AND created_at<=now()-interval '90 days' AND result IS NOT NULL ORDER BY created_at LIMIT 5000);
SELECT tenant_id,id,object_key FROM files WHERE state='deleting' OR (state<>'removed' AND expires_at<=now())
ORDER BY expires_at LIMIT :batch FOR UPDATE SKIP LOCKED;
-- После подтверждения S3 освобождаем резерв места.
UPDATE files SET state='removed' WHERE tenant_id=:tenant AND id=ANY(:removed_ids) AND (state='deleting' OR expires_at<=now());

-- 8a searchChunks. Из кандидатов Qdrant оставляем доступные активные версии в порядке поиска.
SELECT c.rank FROM jsonb_to_recordset(:candidates::jsonb) AS c(rank int, document_id uuid, version_id uuid)
JOIN documents d ON d.tenant_id=:tenant AND d.id=c.document_id AND d.active_version=c.version_id
WHERE d.deleted_at IS NULL AND d.base_id=ANY(:allowed_bases) AND may_use(:tenant,:actor,'base',d.base_id)
ORDER BY c.rank LIMIT :top_k;

-- 8b publishVersion. Проверяем версию под блокировкой. После подтверждения Qdrant переключаем поиск.
SELECT wanted_version,active_version,deleted_at FROM documents WHERE tenant_id=:tenant AND id=:doc FOR UPDATE;
SELECT sha256,published_at,replaces_version FROM originals WHERE tenant_id=:tenant AND document_id=:doc AND version_id=:version;
UPDATE documents SET active_version=:version WHERE tenant_id=:tenant AND id=:doc AND deleted_at IS NULL
  AND wanted_version=:version AND active_version IS DISTINCT FROM :version RETURNING id;
UPDATE originals SET state='ready',published_at=now(),replaces_version=:previous_version
WHERE tenant_id=:tenant AND document_id=:doc AND version_id=:version AND published_at IS NULL;

-- 8c purgeVersion. По метке удаления выбираем все версии и ключи исходников для очистки.
SELECT o.version_id,o.object_id FROM originals o JOIN documents d ON (d.tenant_id,d.id)=(o.tenant_id,o.document_id)
WHERE d.tenant_id=:tenant AND d.id=:doc AND d.deleted_at IS NOT NULL FOR UPDATE OF d;

-- 17a recordUsage. При повторе сравниваем сохранённый расход с сообщением.
INSERT INTO usage_outbox (tenant_id,request_id,agent_id,month_start,reserved_tokens,input_tokens,output_tokens)
VALUES (:tenant,:request_id,:agent,:month,:reserved,:input_tokens,:output_tokens) ON CONFLICT DO NOTHING;
SELECT * FROM usage_outbox WHERE tenant_id=:tenant AND request_id=:request_id;

-- 17b markUsagePublished. Отмечаем подтверждение JetStream.
UPDATE usage_outbox SET published_at=now() WHERE tenant_id=:tenant AND request_id=:request_id AND published_at IS NULL;

-- 17c readPendingUsage. Читаем сообщения без подтверждения для повторной публикации.
SELECT * FROM usage_outbox WHERE published_at IS NULL AND created_at<=now()-interval '10 seconds'
ORDER BY created_at,request_id LIMIT :batch;

-- 17d beginUsageApply. На одном соединении сверяем расход и занимаем одно списание на организацию.
SELECT pg_advisory_lock(hashtextextended(:tenant::text,0));
SELECT * FROM usage_outbox WHERE tenant_id=:tenant AND request_id=:request_id;
-- Если applied_at заполнено, подтверждаем сообщение. Иначе допускаем к KV только владельца записи.
INSERT INTO usage_apply_gate VALUES (:tenant,:request_id) ON CONFLICT DO NOTHING;
SELECT request_id FROM usage_apply_gate WHERE tenant_id=:tenant;

-- 17e finishUsageApply. После записи в KV отмечаем расход и освобождаем место для следующего списания.
UPDATE usage_outbox u SET applied_at=now() FROM usage_apply_gate g
WHERE u.tenant_id=:tenant AND u.request_id=:request_id AND (g.tenant_id,g.request_id)=(u.tenant_id,u.request_id);
DELETE FROM usage_apply_gate WHERE tenant_id=:tenant AND request_id=:request_id;
-- После COMMIT и при досрочном выходе из 17d освобождаем блокировку на том же соединении.
SELECT pg_advisory_unlock(hashtextextended(:tenant::text,0));

-- 18 scheduleDue. Для каждого правила создаём запуск и команду с ключом (правило, плановое время).
SELECT tenant_id,id,owner_id,agent_id,next_fire,config FROM automations WHERE enabled AND next_fire<=now()
ORDER BY next_fire LIMIT 32 FOR UPDATE SKIP LOCKED;
UPDATE automations SET next_fire=next_fire+make_interval(secs=>period_s)
WHERE tenant_id=:tenant AND id=:automation AND next_fire=:planned_at;

-- 21b readEvaluationContext. Исполнитель читает версию агента и параметры набора из своего прогона.
SELECT e.agent_config,e.inputs FROM executions e JOIN work_items w ON (w.tenant_id,w.id)=(e.tenant_id,e.id)
WHERE e.tenant_id=:tenant AND e.id=:id AND e.kind='evaluation' AND w.state='leased' AND w.lease_token=:token AND w.lease_until>now();

-- 21c saveEvaluationExample. Один результат на пример в прогоне.
INSERT INTO evaluation_examples (tenant_id,evaluation_id,example_id,example_index,prompt,reference_answer,answer,passed,explanation)
SELECT :tenant,:id,:example_id,:example_index,:prompt,:reference,:answer,:passed,:explanation
FROM work_items WHERE tenant_id=:tenant AND id=:id AND kind='evaluation' AND state='leased' AND lease_token=:token AND lease_until>now()
ON CONFLICT (tenant_id,evaluation_id,example_id) DO NOTHING;
