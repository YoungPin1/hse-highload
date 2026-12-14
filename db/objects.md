# Файлы в S3

API проверяет права перед чтением файла. Ключ содержит ID организации. Для версии документа object_id постоянен, для набора примеров ключом служит SHA-256 содержимого.

| Связь | Операция | Команда и формат ключа |
|---|---|---|
| 9a | `getOriginal` | `GetObject originals/{tenant_id}/{object_id}` |
| 9b | `deleteOriginal` | `DeleteObject originals/{tenant_id}/{object_id}` |
| 10a | `readTaskFile` | `GetObject files/{tenant_id}/{file_id}` |
| 10b | `writeTaskResult` | `PutObject files/{tenant_id}/{file_id}` |
| 10c | `deleteTaskFile` | `DeleteObject files/{tenant_id}/{file_id}` |
| 11a | `putOriginal` | `PutObject originals/{tenant_id}/{object_id}` |
| 11b | `putTaskFile` | `PutObject files/{tenant_id}/{file_id}` |
| 11c | `getTaskFile` | `GetObject files/{tenant_id}/{file_id}` |
| 11d | `putEvaluationDataset` | `PutObject evaluations/{tenant_id}/{sha256}.json` |
| 22 | `getEvaluationDataset` | `GetObject evaluations/{tenant_id}/{sha256}.json` |

При записи S3 проверяет SHA-256 и условие `If-None-Match: *`. При ответе 412 сервис сверяет сумму через `HeadObject`: та же сумма подтверждает запись, другая даёт 409. Чтение отсутствующего файла даёт 404, удаление по тому же ключу можно повторить.

У каждой версии документа свой ключ. PostgreSQL хранит список ключей и закрывает доступ сразу после удаления документа. Исходники удаляются из S3 за 24 часа. Временный файл доступен 30 дней, личный или общий — до удаления владельцем. S3 подтверждает PUT после записи в нескольких доменах отказа.
