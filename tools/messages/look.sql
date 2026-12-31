-- What is on the iPhone already, see sql.c.
SELECT 'stop', 'these are not the messages of iOS 6.1'
WHERE NOT EXISTS (SELECT 1 FROM _SqliteDatabaseProperties WHERE key = '_ClientVersion' AND value = '6100');
PRAGMA quick_check;
SELECT 'copied', COUNT(*) FROM message WHERE service_center = 'Mac';
SELECT 'member', guid, id FROM chat JOIN chat_handle_join ON chat_id = chat.ROWID JOIN handle ON handle.ROWID = handle_id
WHERE style = 43 AND is_archived = 0;
SELECT 'message', guid FROM message;
