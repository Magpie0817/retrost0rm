-- Removes the messages from the Mac again, see copy.sql. The iPhone's own ones stay as they are.
-- Triggers of iOS 6 remove what only those messages needed: people, files and links between them.

SELECT 'keep', 'if possible';    -- somebody may do this because the iPhone is full
CREATE TEMP TABLE todo (number INTEGER PRIMARY KEY);
INSERT INTO todo SELECT ROWID FROM message WHERE service_center = 'Mac';
-- Their conversations, and those of an interrupted run. iOS 6's own ones have an account.
CREATE TEMP TABLE talk AS SELECT DISTINCT chat_id AS number FROM chat_message_join WHERE message_id IN (SELECT number FROM todo)
    UNION SELECT ROWID FROM chat WHERE account_id IS NULL;
CREATE TEMP TABLE lot (number INTEGER PRIMARY KEY);
SELECT 'mark';
BEGIN IMMEDIATE;
DELETE FROM lot;
INSERT INTO lot SELECT number FROM todo LIMIT 500;
DELETE FROM message_attachment_join WHERE message_id IN (SELECT number FROM lot);
DELETE FROM chat_message_join WHERE message_id IN (SELECT number FROM lot);
DELETE FROM message WHERE ROWID IN (SELECT number FROM lot);
DELETE FROM todo WHERE number IN (SELECT number FROM lot);
UPDATE _SqliteDatabaseProperties SET value = value + 1 WHERE key = '__IMDRecordSequenceNumber';
COMMIT;
SELECT 'again' WHERE EXISTS (SELECT 1 FROM todo);

PRAGMA incremental_vacuum;    -- the file gets smaller, too
PRAGMA quick_check;
SELECT 'copied', COUNT(*) FROM message WHERE service_center = 'Mac';

-- Conversations without any message left go last of all. The message service still knows them: a message that arrives for one
-- after this would belong to none, and nobody would ever see it. So the service starts anew at once.
SELECT 'quiet';
DELETE FROM talk WHERE number IN (SELECT chat_id FROM chat_message_join);
DELETE FROM chat WHERE ROWID IN (SELECT number FROM talk);
DELETE FROM chat_handle_join WHERE chat_id IN (SELECT number FROM talk);
UPDATE _SqliteDatabaseProperties SET value = value + 1 WHERE key = '__IMDRecordSequenceNumber';
COMMIT;
SELECT 'notify', 'at once';
