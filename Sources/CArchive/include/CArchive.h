// Schnittstelle zur libarchive von macOS (/usr/lib/libarchive.2.dylib).
//
// Das macOS-SDK enthält die Bibliothek, aber nicht ihre Header. Hier stehen deshalb nur die
// Funktionen, die MacCortex zum Schreiben (und in Tests zum Lesen) von ZIP-Archiven braucht –
// mit denselben Signaturen wie in libarchive 3.x (archive.h, archive_entry.h; BSD-Lizenz).

#ifndef MACCORTEX_CARCHIVE_H
#define MACCORTEX_CARCHIVE_H

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>
#include <time.h>

struct archive;
struct archive_entry;

#define MC_ARCHIVE_OK 0
#define MC_ARCHIVE_EOF 1
#define MC_ARCHIVE_WARN (-20)

#define MC_AE_IFREG 0100000
#define MC_AE_IFDIR 0040000

// Schreiben
struct archive *archive_write_new(void);
int archive_write_set_format_zip(struct archive *);
int archive_write_set_options(struct archive *, const char *options);
int archive_write_set_passphrase(struct archive *, const char *passphrase);
int archive_write_open_filename(struct archive *, const char *file);
int archive_write_header(struct archive *, struct archive_entry *);
ssize_t archive_write_data(struct archive *, const void *, size_t);
int archive_write_finish_entry(struct archive *);
int archive_write_close(struct archive *);
int archive_write_free(struct archive *);

// Lesen (für Tests)
struct archive *archive_read_new(void);
int archive_read_support_format_zip(struct archive *);
int archive_read_add_passphrase(struct archive *, const char *passphrase);
int archive_read_open_filename(struct archive *, const char *file, size_t block_size);
int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *, size_t);
int archive_read_free(struct archive *);

// Fehler
const char *archive_error_string(struct archive *);

// Einträge
struct archive_entry *archive_entry_new(void);
void archive_entry_free(struct archive_entry *);
// Name als Bytes, wie übergeben. (Die _utf8-Variante wandelt auf macOS in die zerlegte Form NFD um –
// das ergibt unter Windows Namen wie „U¨bersicht“. Zusammen mit `zip:hdrcharset=UTF-8` bleibt NFC erhalten.)
void archive_entry_set_pathname(struct archive_entry *, const char *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
void archive_entry_set_size(struct archive_entry *, int64_t);
void archive_entry_set_filetype(struct archive_entry *, unsigned int);
void archive_entry_set_perm(struct archive_entry *, mode_t);
void archive_entry_set_mtime(struct archive_entry *, time_t, long);
int archive_entry_is_encrypted(struct archive_entry *);

#endif
