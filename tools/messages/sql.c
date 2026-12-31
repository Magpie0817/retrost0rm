/* sql DATABASE COPY SCRIPT : changes the messages on the iPhone with iOS 6's own SQLite, see message_copy.py.
 *
 * COPY is the file with the messages from the Mac, the script calls it "mac" (- for none). The files that belong to them are
 * next to the script, in the folder files. The list "moved" says which of them have gone to their place among the
 * attachments. Rows of the script are printed, but these first words do something:
 *   keep     a copy of the iPhone's messages as they are now, next to the script. With a second word, it's all right if
 *            there isn't enough space for it
 *   quiet    begins a change, at a moment when the iPhone isn't sending a message
 *   mark     the script goes on from here after "again"
 *   again    back to the mark
 *   notify   the message service starts anew with the changed database, that's Apple's own signal for it. Before that, iOS 6
 *            gets time for what it still has to write, but not with a second word
 *   stop     the end. What wasn't committed until then never happened
 *
 * iOS waits up to 30 seconds while the database is locked, so a script has to do its work in small steps. And because it only
 * looks every 100 ms whether it is still locked, there is a pause between two of them every now and then, and before "quiet". */
#include <dirent.h>
#include <fcntl.h>
#include <notify.h>
#include <signal.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define CHANGED "com.apple.imdpersistence.mandatory_db_reconnect_required"
#define FILES "/Attachments/"
enum { LONGEST = 1024 };        /* of a path */

struct name { struct name *next; char text[]; };
static struct name *gone;
static char folder[LONGEST];    /* of the database, without /private, like iOS writes it */
static char here[LONGEST];      /* of the script */

static void where(sqlite3_context *context, int count, sqlite3_value **values) {
    (void)count, (void)values;
    sqlite3_result_text(context, folder, -1, SQLITE_STATIC);
}

/* Brings a file from the Mac to its place among the attachments. Returns whether it's there. */
static void take(sqlite3_context *context, int count, sqlite3_value **values) {
    const char *name = (const char *)sqlite3_value_text(values[0]), *path = (const char *)sqlite3_value_text(values[1]);
    char from[2 * LONGEST], to[2 * LONGEST];
    (void)count;
    snprintf(from, sizeof from, "%s/files/%s", here, name ? name : "");
    snprintf(to, sizeof to, "%s" FILES "%s", folder, path ? path : "");
    for (char *slash = to + strlen(folder) + 1; (slash = strchr(slash, '/')); *slash++ = '/') {
        *slash = 0;
        mkdir(to, 0700);
    }
    if (name && path) {
        static FILE *list;
        char moved[2 * LONGEST];
        snprintf(moved, sizeof moved, "%s/moved", here);
        if (list || (list = fopen(moved, "a"))) fprintf(list, "%s\t%s\n", name, path), fflush(list);
        rename(from, to);
    }
    sqlite3_result_int(context, name && path && !access(to, R_OK));
}

/* If the iPhone goes off in the middle of a step, its messages never happened, but its files have moved already. They go back. */
static void put_back(sqlite3 *db) {
    char moved[2 * LONGEST], line[2 * LONGEST], from[2 * LONGEST], to[2 * LONGEST];
    sqlite3_stmt *known;
    snprintf(moved, sizeof moved, "%s/moved", here);
    FILE *list = fopen(moved, "r");
    if (!list) return;
    if (!sqlite3_prepare_v2(db, "SELECT 1 FROM attachment WHERE guid = ?", -1, &known, 0)) {
        while (fgets(line, sizeof line, list)) {
            char *path = strchr(line, '\t'), *end = strchr(line, '\n'), *dot;
            if (!path || !end) continue;
            *path++ = *end = 0;
            if (!(dot = strrchr(line, '.'))) continue;    /* the name is the guid and an ending */
            sqlite3_bind_text(known, 1, line, (int)(dot - line), SQLITE_STATIC);
            if (sqlite3_step(known) == SQLITE_DONE) {
                snprintf(from, sizeof from, "%s" FILES "%s", folder, path);
                snprintf(to, sizeof to, "%s/files/%s", here, line);
                rename(from, to);
                *strrchr(from, '/') = 0;
                rmdir(from);
            }
            sqlite3_reset(known);
        }
        unlink(moved);
    }
    sqlite3_finalize(known);
    fclose(list);
}

/* A trigger of Apple's calls this for each file that no message needs anymore. It may only go after the commit. */
static void forget(sqlite3_context *context, int count, sqlite3_value **values) {
    const char *path = (const char *)sqlite3_value_text(values[0]);
    size_t start = strlen(folder), size = path ? strlen(path) + 1 : 0;
    struct name *new;
    (void)context, (void)count;
    if (size <= start + sizeof FILES || strncmp(path, folder, start) || strncmp(path + start, FILES, sizeof FILES - 1)
        || strstr(path, "/../") || !(new = malloc(sizeof *new + size))) return;
    memcpy(new->text, path, size);
    new->next = gone;
    gone = new;
}

/* Each file has a folder of its own, like Attachments/0a/10/GUID/NAME. iOS 6 puts a small picture for the conversation there, too. */
static void clean(void) {
    while (gone) {
        struct name *next = gone->next;
        char *slash = strrchr(gone->text, '/'), path[2 * LONGEST];
        int depth = 0;
        for (char *c = gone->text + strlen(folder) + sizeof FILES - 1; *c; c++) depth += *c == '/';
        unlink(gone->text);
        *slash = 0;
        DIR *own = depth == 3 ? opendir(gone->text) : 0;
        for (struct dirent *file; own && (file = readdir(own));) {
            snprintf(path, sizeof path, "%s/%s", gone->text, file->d_name);
            if (file->d_type == DT_REG) unlink(path);
        }
        if (own) closedir(own);
        rmdir(gone->text);
        free(gone);
        gone = next;
    }
}

/* The highest date up to this message, if they come in the order of their numbers. One after the second date is wrong. */
static void highest(sqlite3_context *context, int count, sqlite3_value **values) {
    static sqlite3_int64 most;
    sqlite3_int64 date = sqlite3_value_int64(values[0]);
    (void)count;
    if (date > most && date <= sqlite3_value_int64(values[1])) most = date;
    sqlite3_result_int64(context, most);
}

/* Whether a message is on its way. iOS 6 still has to write down how that ends. If it can't, because the message has another
 * number or the service starts anew, the person reads "Not Delivered" and sends it twice. This waits two minutes at most. */
static int sending(sqlite3 *db) {
    static int patience = 120;
    sqlite3_stmt *statement;
    int found = !sqlite3_prepare_v2(db, "SELECT 1 FROM (SELECT * FROM message ORDER BY ROWID DESC LIMIT 100)"
                                        " WHERE is_from_me = 1 AND is_sent = 0 AND error = 0", -1, &statement, 0)
        && sqlite3_step(statement) == SQLITE_ROW;
    sqlite3_finalize(statement);
    return found && patience-- > 0;
}

static void make_room(void) {
    usleep(150000);
}

static int begin(sqlite3 *db) {
    int state;
    make_room();
    while (!(state = sqlite3_exec(db, "BEGIN IMMEDIATE", 0, 0, 0)) && sending(db)) {
        sqlite3_exec(db, "ROLLBACK", 0, 0, 0);
        sleep(1);
    }
    return state;
}

static void notify(sqlite3 *db, int at_once) {
    if (!at_once) {
        do sleep(1);
        while (sending(db));
    }
    notify_post(CHANGED);
}

static int keep(sqlite3 *db) {
    char path[2 * LONGEST];
    sqlite3 *copy = 0;
    sqlite3_backup *work = 0;
    int done = 0;
    snprintf(path, sizeof path, "%s/before.db", here);
    unlink(path);
    if (!sqlite3_open(path, &copy)) work = sqlite3_backup_init(copy, "main", db, "main");
    if (work) {
        done = sqlite3_backup_step(work, -1) == SQLITE_DONE;
        done &= sqlite3_backup_finish(work) == SQLITE_OK;
    }
    if (!done) fprintf(stderr, "the messages can't be kept: %s\n", sqlite3_errmsg(copy));
    sqlite3_close(copy);
    if (!done) unlink(path);
    return done;
}

static char *contents(const char *path) {
    char *text = 0;
    int file = open(path, O_RDONLY);
    off_t size = file < 0 ? -1 : lseek(file, 0, SEEK_END);
    if (size > 0 && (text = calloc(1, size + 1)) && (lseek(file, 0, SEEK_SET) || read(file, text, size) != size)) text = 0;
    if (file >= 0) close(file);
    return text;
}

static int run(sqlite3 *db, const char *text) {
    const char *mark = text;
    time_t last = 0;    /* when there was a pause */
    while (*text) {
        sqlite3_stmt *statement;
        const char *rest, *next;
        int state = sqlite3_prepare_v2(db, text, -1, &statement, &rest), begins = 0, ends = 0;
        if (state == SQLITE_OK && !statement) break;    /* only a comment is left */
        for (next = rest; state == SQLITE_OK && (state = sqlite3_step(statement)) == SQLITE_ROW; state = SQLITE_OK) {
            const char *word = (const char *)sqlite3_column_text(statement, 0);
            if (word && !strcmp(word, "mark")) mark = rest;
            else if (word && !strcmp(word, "again")) next = mark;
            else if (word && !strcmp(word, "quiet")) begins = 1;
            else if (word && !strcmp(word, "notify")) ends = sqlite3_column_count(statement);
            else if (word && !strcmp(word, "keep")) {
                if (!keep(db) && sqlite3_column_count(statement) == 1) return 2;
            }
            else for (int column = 0, all = sqlite3_column_count(statement); column < all; column++) {
                const char *value = (const char *)sqlite3_column_text(statement, column);
                printf("%s%c", value ? value : "", column == all - 1 ? '\n' : '\t');
            }
            if (word && !strcmp(word, "stop")) return 3;
        }
        sqlite3_finalize(statement);
        if (state != SQLITE_DONE || (begins && begin(db))) {
            fprintf(stderr, "%s, at: %.60s\n", sqlite3_errmsg(db), text + strspn(text, " \n"));
            return 2;
        }
        if (ends) notify(db, ends > 1);
        if (next == mark && time(0) >= last + 2) {
            make_room();
            last = time(0);
        }
        if (sqlite3_get_autocommit(db)) clean();
        fflush(stdout);
        text = next;
    }
    return 0;
}

static void folder_of(const char *path, char result[LONGEST]) {
    char *slash;
    snprintf(result, LONGEST, "%s", path);
    if ((slash = strrchr(result, '/'))) *slash = 0;
}

int main(int count, char **words) {
    sqlite3 *db;
    sqlite3_stmt *attach;
    char *script = count == 4 ? contents(words[3]) : 0;
    if (!script) return fprintf(stderr, "sql DATABASE COPY SCRIPT\n"), 1;
    folder_of(words[1] + (strncmp(words[1], "/private/", 9) ? 0 : 8), folder);
    folder_of(words[3], here);
    /* If the cable is pulled, the script still does all of its work, and the next one waits for that. */
    signal(SIGPIPE, SIG_IGN);
    signal(SIGHUP, SIG_IGN);
    if (flock(open(here, O_RDONLY), LOCK_EX)) return fprintf(stderr, "can't wait for the last run\n"), 1;
    if (sqlite3_open_v2(words[1], &db, SQLITE_OPEN_READWRITE, 0) || sqlite3_busy_timeout(db, 20000)
        || sqlite3_create_function(db, "delete_attachment_path", 1, SQLITE_UTF8, 0, forget, 0, 0)
        || sqlite3_create_function(db, "folder", 0, SQLITE_UTF8, 0, where, 0, 0)
        || sqlite3_create_function(db, "highest", 2, SQLITE_UTF8, 0, highest, 0, 0)
        || sqlite3_create_function(db, "take", 2, SQLITE_UTF8, 0, take, 0, 0)
        || sqlite3_prepare_v2(db, "ATTACH ? AS mac", -1, &attach, 0) || sqlite3_bind_text(attach, 1, words[2], -1, SQLITE_STATIC)
        || (strcmp(words[2], "-") && sqlite3_step(attach) != SQLITE_DONE) || sqlite3_finalize(attach))
        return fprintf(stderr, "%s\n", sqlite3_errmsg(db)), 1;
    put_back(db);
    int result = run(db, script);
    sqlite3_close(db);
    return result;
}
