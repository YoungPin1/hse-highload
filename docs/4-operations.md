# ДЗ 4. Управление трафиком, доставка и наблюдаемость

## 1. Управление трафиком через Istio

Внешний шлюз направляет запросы пользователей в `assistant-api`, а внутренний передаёт запросы к моделям. Строгий mTLS включил на всех портах приложений, кроме порта метрик.

### MAPPING

В третьем столбце указал время в мс, а бюджет вынес отдельно там, где он отличается от таймаута одной попытки.

| Связь | Операция и идемпотентность | Бюджет, таймаут, попытки и пауза | Ресурс и маршрут | timeout | retries |
|---|---|---|---|---|---|
| 1a | runAgent (async), да | 1 × 1800 | public / task | 1800ms | attempts: 0 |
| 1b, 1e | getTask, listSessionEvents, да | 1 × 900 | public / read | 900ms | attempts: 0 |
| 1c, 1g, 1j, 1q | resolveHITL, deleteDocument, submitEvent, cancelSessionInput, да | 1 × 1800 | public / command | 1800ms | attempts: 0 |
| 1d | runAgent (sse), да | 1 × 295000 | public / chat | 295s | attempts: 0 |
| 1f, 1n | putDocument, putFile, да | 1 × 15000 | public / upload | 15s | attempts: 0 |
| 1h, 1i, 1k, 1p | putBase, putAutomation, putAgent, deleteFile, да | 1 × 1400 | public / settings | 1400ms | attempts: 0 |
| 1l | startEvaluation, да | 1 × 5000 | public / start | 5s | attempts: 0 |
| 1m | getEvaluation, да | 1 × 3500 | public / report | 3500ms | attempts: 0 |
| 1o | getFile, да | 1 × 12000 | public / download | 12s | attempts: 0 |
| 4a | generate (задача), нет | 960 000 на 12 вызовов, 1 × 410 000 на вызов | model-api / task | 410s | attempts: 0 |
| 4b | generate (чат), нет | 210 000 на 3 вызова, 1 × 110 000 на вызов | model-api / generate | 110s | attempts: 0 |
| 4c | generate (тест), нет | 1 × 70 000 | model-api / test | 70s | attempts: 0 |
| 5a | chunk_search_api_v1_<wbr>vector_stores__<wbr>vector_store_id__<wbr>chunk_search_post, да | 8000, 2 × 3900 + 200 | rag-service / search | 8s | attempts: 1, perTryTimeout: 3900ms, retryOn: connect-failure, reset, refused-stream, 503, 504, backoff: 200ms |
| 5b | indexDocument, да | 450000, 1 × 440000 | rag-service / index | 440s | attempts: 0 |
| 5c | purgeDocument, да | 85000, 1 × 80000 | rag-service / purge | 80s | attempts: 0 |
| 6 | execute, нет | 1 × 25000 | sandbox / execute | 25s | attempts: 0 |
| 15 | checkToolPolicy, да | 1 × 550 | guardrails / tool | 550ms | attempts: 0 |
| 16a | validateContent (запрос), да | 700, 2 × 300 + 50 | guardrails / input | 700ms | attempts: 1, perTryTimeout: 300ms, retryOn: connect-failure, reset, 500, 503, 504, backoff: 50ms |
| 16b | validateContent (ответ), да | 2 800 на ответ (до 8 окон), 1 × 350 на окно | guardrails / output | 350ms | attempts: 0 |
| 23 | runAgent (is_test=true), да | 1 × 80 000 | assistant-api / example | 80s | attempts: 0 |
| 24 | generate (судья), нет | 1 × 110 000 | model-api / generate | 110s | attempts: 0 |

Чтобы Istio выбрал нужный таймаут для `POST /v1/chat/completions`, `agent-worker` передаёт `x-call: task` для автономных задач и `x-call: test` для тестовых примеров, а запросы в чате и вызовы модели-судьи идут без этого заголовка.

При вызове `POST /api/v1/guardrails/validate` сервис `model-api` добавляет `x-call: input` только для входного сообщения, поэтому при сбое Istio может повторить его проверку, а проверку ответа модели не повторяет.

Внутри mesh повторы отключил в сервисах (`MESH_HTTP_RETRIES=0`), чтобы запросы повторял только Istio. Вне mesh таймауты и повторы задаю в клиентах PostgreSQL, S3, NATS, Qdrant и MCP.

### POOL

| Поле в DestinationRule для assistant-api | Значение | Влияние на запросы при нагрузке или отказе |
|---|---|---|
| trafficPolicy.loadBalancer.simple | LEAST_REQUEST | Из двух случайных реплик прокси выбирает ту, у которой меньше активных запросов. |
| trafficPolicy.connectionPool.tcp.maxConnections | 100 | Если у прокси уже открыто 100 соединений с API, он не откроет ещё одно. |
| trafficPolicy.outlierDetection.consecutive5xxErrors | 5 | Прокси временно исключает реплики после пяти ответов 5xx подряд, но не более 25% реплик одновременно. |

## 2. Доставка через Argo CD

В каждом кластере заранее создаю пространство имён `assistant`, чтобы проекту Argo CD хватало прав в его пределах.

В dev Argo CD автоматически применяет изменения, удаляет устаревшие ресурсы и отменяет ручные правки, чтобы стенд соответствовал версии в Git. В prod запускаю синхронизацию вручную, чтобы выбрать проверенный в dev коммит, подтвердить удаления и не затереть экстренные правки.

В prod числом реплик `assistant-api` управляет HPA, поэтому при сравнении и синхронизации Argo CD игнорирует поле `spec.replicas`.

Через `ApplicationSet` настройки из `monitoring/scrape` попадают во все кластеры, а правила из `monitoring/rules` только в `dev-app` и `prod-app`, где шлюзы обрабатывают запросы к истории чата.

## 3. Сбор метрик

### SCRAPE

| Источник | Вид и имя ресурса сбора | Селектор | Порт | Путь | interval |
|---|---|---|---|---|---|
| Входной шлюз в istio-system | PodMonitor gateway | istio=ingressgateway | http-envoy-prom (15090) | /stats/prometheus | 30s |
| assistant-api, agent-worker, model-api, rag-service, sandbox, guardrails, job-scheduler, evaluator, qwen4, rag-models | PodMonitor assistant | sidecar.istio.io/inject=true | metrics (9090) | /metrics | 30s |
| Прокси Istio этих же подов | PodMonitor assistant | sidecar.istio.io/inject=true | http-envoy-prom (15090) | /stats/prometheus | 30s |

Prometheus находит `PodMonitor` и `PrometheusRule` по метке `release: monitoring` и опрашивает поды напрямую, включая обработчики без `Service`. Чтобы избежать двойного сбора, в Istio отключил объединение метрик приложений и прокси.

При интервале опроса 30 с даже в самом коротком окне (5 минут) набирается 10 измерений, а требуется хотя бы четыре.

## 4. Доступность и задержка

Когда сотрудник открывает чат (S2), клиент запрашивает последние 50 сообщений через `GET /api/v1/sessions/{session_id}/events?limit=50`. Шлюз ставит метку `scenario="history"`, если сотрудник читает первую страницу своего диалога без поиска и фильтров.

### SLI

| НФТ из ДЗ-1 | SLO и окно | Бюджет ошибок | Ряд и файл правил | Бакет | Алерт | Окна и порог алерта | severity |
|---|---|---|---|---|---|---|---|
| A4. Доступность истории | 99,9% за 30 суток | 0,1%, 7 500 отказов | history:errors:ratio30d в monitoring/rules/history.yaml | - | HistoryErrors | 1 ч и 5 мин, 14,4 раза | page |
| T4. Последние 50 сообщений, p99 ≤ 1 с | 99% за 30 суток | 1%, 75 000 превышений | history:slow:ratio30d в monitoring/rules/history.yaml | 1000 мс | HistorySlow | 1 ч и 5 мин, 14,4 раза | page |

Для обоих SLI использую метрики входного шлюза вместо метрик API и браузера из ДЗ-2. При расчёте доступности исключаю ошибки формата, ошибки доступа и превышение квоты, а задержку измеряю по успешным ответам с помощью готового бакета Istio на 1000 мс.

В prod увеличил срок хранения метрик с 10 до 31 дня, чтобы считать SLI за 30 суток. При 300 000 активных рядов на кластер и 2 байтах на отсчёт потребуется 300 000 × 31 × 86 400 / 30 × 2 ≈ 49,9 ГиБ. Выделенных 100 ГиБ достаточно с учётом журнала и индекса.

## 5. Оповещения

За порог взял расход 2% месячного бюджета ошибок за час, что в 14,4 раза выше нормы (0,02 × 30 × 24). Каждый алерт срабатывает, если в обоих окнах превышен его порог (1,44% для отказов и 14,4% для медленных ответов).

Prometheus Operator загружает правила из `PrometheusRule history`, а Prometheus отправляет оповещения в Alertmanager.

## 6. Локальная проверка

Из корня репозитория запускаю `bash scripts/check.sh hw4`. Скрипт проверяет `infra/platform`, все три релиза Helm в dev и prod, манифесты Argo CD и мониторинга, а также правила Prometheus.

Использовал Terraform 1.13.5, Helm 3.19.4, kubeconform 0.8.0, yq 4.48.2 и promtool 3.5.0. Схемы Kubernetes 1.35.6 взял из каталога kubeconform, а схемы CRD из чартов Istio 1.32.1, kube-prometheus-stack 96.2.1 и манифестов Argo CD v3.2.3.
