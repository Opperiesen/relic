// C facade over libtorrent, imported in Swift as the RelicTorrent module.
// Keeps libtorrent and Boost headers out of Swift.
// Torrents are identified by their v1 infohash as 40 lowercase hex characters.
#ifndef RELIC_TORRENT_H
#define RELIC_TORRENT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rt_session rt_session;

typedef struct {
    int64_t total_done;    // bytes of selected files on disk and verified
    int64_t uploaded;      // all-time upload of this torrent
    int download_rate;     // payload bytes/s
    int upload_rate;       // payload bytes/s
    int peers;
    int seeds;
    int paused;
    int error;             // 1 if libtorrent reports an error for this torrent
} rt_status;

// `resume_dir` holds one <infohash>.resume file per torrent; they are loaded here and written by
// rt_save_resume. `listen_interfaces` / `outgoing_interfaces` use libtorrent syntax ("utun3:6881", "utun3");
// NULL or "" keeps libtorrent's default.
rt_session *rt_session_create(const char *resume_dir, const char *listen_interfaces, const char *outgoing_interfaces);
void rt_session_destroy(rt_session *session);

void rt_set_interfaces(rt_session *session, const char *listen_interfaces, const char *outgoing_interfaces);
void rt_set_session_paused(rt_session *session, int paused);

// Payload rate limits in bytes/s; 0 = unlimited.
void rt_set_rate_limits(rt_session *session, int download, int upload);

// Index of the file whose path inside the torrent ends with `relative_path`, or -1.
int rt_file_index(const char *torrent_path, const char *relative_path, char *error, size_t error_len);

// Downloads file `file_index` of the .torrent at `torrent_path` to the absolute path `dest_path`.
// Adds the torrent if the session doesn't have it yet; other files keep their priority.
// Writes the torrent id (41 bytes with the terminator) to `id_out`. Returns 0, or -1 with `error` filled.
int rt_want_file(rt_session *session, const char *torrent_path, int file_index, const char *dest_path,
                 char *id_out, char *error, size_t error_len);

// Stops downloading that file (priority 0). Already downloaded data stays where it is.
int rt_unwant_file(rt_session *session, const char *torrent_id, int file_index);

// Moves a file of the torrent to the absolute path `dest_path` (e.g. drop the ".part" suffix).
int rt_rename_file(rt_session *session, const char *torrent_id, int file_index, const char *dest_path);

// Bytes of that file downloaded so far, and its size. Returns 0, or -1 for an unknown torrent.
int rt_get_file_progress(rt_session *session, const char *torrent_id, int file_index, int64_t *done, int64_t *size);

int rt_get_status(rt_session *session, const char *torrent_id, rt_status *out);
int rt_set_torrent_paused(rt_session *session, const char *torrent_id, int paused);

// Removes the torrent from the session (files stay on disk) and deletes its resume file.
int rt_remove_torrent(rt_session *session, const char *torrent_id);

// Writes resume data of every torrent to `resume_dir`. Waits up to `timeout_ms`. Returns how many were written.
int rt_save_resume(rt_session *session, int timeout_ms);

#ifdef __cplusplus
}
#endif

#endif
