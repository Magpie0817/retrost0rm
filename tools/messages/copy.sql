-- Puts the messages from the Mac into the iPhone's database, see sql.c. iOS 6 has SQLite 3.7.13.
--
-- iOS 6 shows messages in the order of their numbers, not of their dates. So the older ones need smaller numbers than those
-- that are there, and new numbers start at ten million to leave room for that. The iPhone's own messages only move if there is
-- no room, and then to numbers that were never used: iOS 6 may still be about to change or delete one by its old number. All
-- of that and the adding happens in small steps, the newest first. If it is interrupted, everything is in order, only the
-- oldest ones are missing, and the next run adds them.

SELECT 'stop', 'these are not the messages of iOS 6.1'
WHERE NOT EXISTS (SELECT 1 FROM _SqliteDatabaseProperties WHERE key = '_ClientVersion' AND value = '6100');
SELECT 'keep';

BEGIN IMMEDIATE;

-- All messages in one line. own is the number of one that the iPhone has already, new the one of a message from the Mac.
-- The iPhone's own ones stay in the order in which they came. One that was late counts as new as the one before it, and so does
-- one from the future. That's more than a day from now, not from when the Mac was read: that can be hours ago.
CREATE TEMP TABLE there (own INTEGER PRIMARY KEY, date INTEGER);
INSERT INTO there SELECT ROWID, highest(date, (SELECT MAX(now, strftime('%s', 'now') - 978307200) + 86400 FROM mac.made))
    FROM message NOT INDEXED ORDER BY ROWID;
CREATE TEMP TABLE line (spot INTEGER PRIMARY KEY, own INTEGER, new INTEGER, place INTEGER);
INSERT INTO line (own, new) SELECT own, new FROM (
    SELECT own, NULL AS new, date FROM there
    UNION ALL
    SELECT NULL, id, date FROM mac.messages WHERE guid NOT IN (SELECT guid FROM message))
ORDER BY date, own IS NULL, own, new;
CREATE INDEX temp.line_own ON line (own);

-- From the first own message to the first new one after it nothing has to move.
INSERT INTO sqlite_sequence (name, seq) SELECT 'message', 0 WHERE NOT EXISTS (SELECT 1 FROM sqlite_sequence WHERE name = 'message');
CREATE TEMP TABLE stay AS SELECT
    (SELECT MIN(spot) FROM line WHERE own IS NOT NULL) AS first,
    (SELECT MIN(own) FROM line) AS lowest,
    (SELECT MAX(spot) + 1 FROM line) AS next,
    (SELECT MAX(seq, IFNULL((SELECT MAX(own) FROM line), 0)) FROM sqlite_sequence WHERE name = 'message') AS used;
UPDATE stay SET next = (SELECT MIN(spot) FROM line WHERE own IS NULL AND spot > first)
WHERE EXISTS (SELECT 1 FROM line WHERE own IS NULL AND spot > first);
UPDATE line SET place = (SELECT MAX(10000000, used) FROM stay) + spot WHERE (SELECT lowest IS NULL OR lowest < first FROM stay);
UPDATE line SET place = (SELECT lowest - first FROM stay) + spot WHERE place IS NULL AND spot < (SELECT first FROM stay);
UPDATE line SET place = own WHERE place IS NULL AND spot < (SELECT next FROM stay);
UPDATE line SET place = (SELECT used + 1 - next FROM stay) + spot WHERE place IS NULL;

-- The next message that arrives comes after all of them.
UPDATE sqlite_sequence SET seq = MAX(seq, (SELECT IFNULL(MAX(place), 0) FROM line)) WHERE name = 'message';
UPDATE _SqliteDatabaseProperties SET value = value + 1 WHERE key = '__IMDRecordSequenceNumber';

-- Who has left a group on the Mac would still get what is written there on the iPhone.
DELETE FROM chat_handle_join WHERE ROWID IN (
    SELECT j.ROWID FROM mac.talks AS t JOIN chat ON chat.room_name = t.room JOIN chat_handle_join AS j ON j.chat_id = chat.ROWID
    JOIN handle ON handle.ROWID = j.handle_id
    WHERE handle.id NOT IN (SELECT name FROM mac.members JOIN mac.people ON id = person WHERE talk = t.id));

CREATE TEMP TABLE move (place INTEGER PRIMARY KEY, own INTEGER);
INSERT INTO move SELECT place, own FROM line WHERE own != place;
CREATE TEMP TABLE todo (place INTEGER PRIMARY KEY, new INTEGER);
INSERT INTO todo SELECT place, new FROM line WHERE new IS NOT NULL;
COMMIT;

CREATE TEMP TABLE step (own INTEGER PRIMARY KEY, place INTEGER);
SELECT 'mark';
SELECT 'quiet';
DELETE FROM step;
INSERT INTO step SELECT own, place FROM move ORDER BY place DESC LIMIT 5000;
UPDATE message SET ROWID = (SELECT place FROM step WHERE own = message.ROWID) WHERE ROWID IN (SELECT own FROM step);
UPDATE chat_message_join SET message_id = (SELECT place FROM step WHERE own = message_id) WHERE message_id IN (SELECT own FROM step);
UPDATE message_attachment_join SET message_id = (SELECT place FROM step WHERE own = message_id) WHERE message_id IN (SELECT own FROM step);
DELETE FROM move WHERE place IN (SELECT place FROM step);
COMMIT;
SELECT 'again' WHERE EXISTS (SELECT 1 FROM move);

CREATE TEMP TABLE lot (place INTEGER PRIMARY KEY, new INTEGER);
CREATE TEMP TABLE person (new INTEGER PRIMARY KEY, number INTEGER);
CREATE TEMP TABLE talk (new INTEGER PRIMARY KEY, number INTEGER);
-- In the first step, people who have joined a group come along even if nobody has written there since.
INSERT INTO talk (new) SELECT id FROM mac.talks AS t JOIN chat ON chat.guid = t.guid WHERE room IS NOT NULL AND is_archived = 0;
SELECT 'mark';
BEGIN IMMEDIATE;
DELETE FROM lot;
INSERT INTO lot SELECT place, new FROM todo ORDER BY place DESC LIMIT 1000;

-- The people and conversations that these messages need, also if they have just been deleted on the iPhone. iOS 6 finds the
-- account of a conversation by itself.
DELETE FROM talk WHERE number NOT IN (SELECT ROWID FROM chat);
DELETE FROM person WHERE number NOT IN (SELECT ROWID FROM handle);
INSERT OR IGNORE INTO talk (new) SELECT talk FROM lot JOIN mac.messages AS m ON m.id = lot.new;
INSERT OR IGNORE INTO person (new) SELECT person FROM mac.members WHERE talk IN (SELECT new FROM talk WHERE number IS NULL);
INSERT OR IGNORE INTO person (new) SELECT person FROM lot JOIN mac.messages AS m ON m.id = lot.new WHERE person IS NOT NULL;
INSERT INTO handle (id, country, service, uncanonicalized_id)
    SELECT name, country, service, original FROM mac.people AS p WHERE id IN (SELECT new FROM person WHERE number IS NULL)
    AND NOT EXISTS (SELECT 1 FROM handle WHERE handle.id = p.name AND handle.service = p.service);
UPDATE person SET number = (SELECT handle.ROWID FROM handle, mac.people AS p
                            WHERE p.id = person.new AND handle.id = p.name AND handle.service = p.service) WHERE number IS NULL;
INSERT INTO chat (guid, style, state, chat_identifier, service_name, room_name)
    SELECT guid, style, 3, name, service, room FROM mac.talks AS t WHERE id IN (SELECT new FROM talk WHERE number IS NULL)
    AND NOT EXISTS (SELECT 1 FROM chat WHERE chat.guid = t.guid);
CREATE TEMP TABLE here AS SELECT talk.new, chat.ROWID AS number FROM talk JOIN mac.talks AS t ON t.id = talk.new
    JOIN chat ON chat.guid = t.guid WHERE talk.number IS NULL;
INSERT OR IGNORE INTO chat_handle_join (chat_id, handle_id)
    SELECT here.number, person.number FROM here JOIN mac.members AS m ON m.talk = here.new JOIN person ON person.new = m.person;
UPDATE chat SET is_archived = 0 WHERE is_archived != 0 AND ROWID IN (SELECT number FROM here);
UPDATE talk SET number = (SELECT number FROM here WHERE here.new = talk.new) WHERE number IS NULL;
DROP TABLE here;

-- An own message has to count as sent and delivered, or iOS 6 sends it again. service_center tells the copied ones from the others.
INSERT OR IGNORE INTO message (ROWID, guid, text, attributedBody, subject, handle_id, service, service_center, version, date, date_read,
                               date_delivered, is_from_me, is_read, is_finished, is_sent, is_delivered)
    SELECT place, m.guid, m.text, m.body, m.subject, IFNULL(person.number, 0), m.service, 'Mac', 10, m.date, m.date_read,
           m.date_delivered, m.from_me, m.read, 1, m.from_me, m.from_me
    FROM lot JOIN mac.messages AS m ON m.id = lot.new LEFT JOIN person ON person.new = m.person;
-- One that has arrived in the meantime stays as it is.
DELETE FROM lot WHERE place NOT IN (SELECT message.ROWID FROM message, lot, mac.messages AS m
                                    WHERE message.ROWID = lot.place AND m.id = lot.new AND message.guid = m.guid);
INSERT INTO chat_message_join (chat_id, message_id)
    SELECT talk.number, place FROM lot JOIN mac.messages AS m ON m.id = lot.new JOIN talk ON talk.new = m.talk;
-- A file that the iPhone has already stays as it is.
INSERT OR IGNORE INTO attachment (guid, created_date, start_date, filename, uti, mime_type, transfer_state, is_outgoing)
    SELECT f.guid, f.date, f.date, folder() || '/Attachments/' || f.path, f.uti, f.mime, 5, f.from_me
    FROM lot JOIN mac.parts AS p ON p.message = lot.new JOIN mac.files AS f ON f.id = p.file
    WHERE CASE WHEN EXISTS (SELECT 1 FROM attachment WHERE attachment.guid = f.guid) THEN 0 ELSE take(f.sent, f.path) END;
INSERT OR IGNORE INTO message_attachment_join (message_id, attachment_id)
    SELECT place, attachment.ROWID FROM lot JOIN mac.parts AS p ON p.message = lot.new JOIN mac.files AS f ON f.id = p.file
    JOIN attachment ON attachment.guid = f.guid ORDER BY place, p.position;
DELETE FROM todo WHERE place IN (SELECT place FROM todo ORDER BY place DESC LIMIT 1000);
COMMIT;
SELECT 'again' WHERE EXISTS (SELECT 1 FROM todo);

PRAGMA quick_check;
SELECT 'copied', COUNT(*) FROM message WHERE service_center = 'Mac';
SELECT 'notify';
