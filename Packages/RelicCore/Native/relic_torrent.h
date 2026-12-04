// C facade over libtorrent, imported in Swift as the RelicTorrent module.
// Keeps libtorrent and Boost headers out of Swift.
#ifndef RELIC_TORRENT_H
#define RELIC_TORRENT_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct rt_session rt_session;

typedef struct {
    int64_t wanted;        // bytes selected for download
    int64_t wanted_done;   // bytes of those already on disk and verified
    int64_t uploaded;      // all-time upload of this torrent
    int download_rate;     // payload bytes/s
    int upload_rate;       // payload bytes/s
    int peers;
    int seeds;
    int state;             // libtorrent torrent_status::state_t
    int finished;          // 1 when every selected file is complete
} rt_status;

// `listen_interfaces` / `outgoing_interfaces` use libtorrent syntax ("0.0.0.0:51413", "utun3"); NULL or "" keeps the default.
rt_session *rt_session_create(const char *listen_interfaces, const char *outgoing_interfaces);
void rt_session_destroy(rt_session *session);

// Index of the file whose path inside the torrent ends with `relative_path`, or -1.
int rt_file_index(const char *torrent_path, const char *relative_path, char *error, size_t error_len);

// Downloads only file `file_index` of the .torrent at `torrent_path`, saved flat as `save_dir`/<file name>.
// Returns a handle >= 0, or -1 with `error` filled.
int rt_add_file(rt_session *session, const char *torrent_path, int file_index, const char *save_dir, char *error, size_t error_len);

// Returns 0 and fills `out`, or -1 for an unknown handle.
int rt_get_status(rt_session *session, int handle, rt_status *out);

#ifdef __cplusplus
}
#endif

#endif
