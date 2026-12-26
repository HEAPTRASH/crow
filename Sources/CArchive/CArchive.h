// macOS ships libarchive without its headers. These are the calls Crow uses, declared as in libarchive 3.7 (BSD-2-Clause).
#include <sys/types.h>

struct archive;
struct archive_entry;

#define ARCHIVE_OK 0
#define ARCHIVE_WARN (-20)
#define ARCHIVE_FORMAT_RAW 0x90000

struct archive *archive_read_new(void);
int archive_read_support_filter_gzip(struct archive *);
int archive_read_support_filter_bzip2(struct archive *);
int archive_read_support_filter_xz(struct archive *);
int archive_read_support_format_zip(struct archive *);
int archive_read_support_format_tar(struct archive *);
int archive_read_support_format_cpio(struct archive *);
int archive_read_support_format_7zip(struct archive *);
int archive_read_support_format_xar(struct archive *);
int archive_read_support_format_raw(struct archive *);
int archive_read_open_fd(struct archive *, int fd, size_t block_size);
int archive_read_open_memory(struct archive *, const void *, size_t);
int archive_read_next_header(struct archive *, struct archive_entry **);
ssize_t archive_read_data(struct archive *, void *, size_t);
int archive_read_free(struct archive *);
int archive_format(struct archive *);
int archive_filter_count(struct archive *);
mode_t archive_entry_filetype(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);
int archive_entry_is_encrypted(struct archive_entry *);
