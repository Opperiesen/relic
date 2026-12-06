#include "relic_torrent.h"

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/hex.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/settings_pack.hpp>
#include <libtorrent/torrent_handle.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/write_resume_data.hpp>

#include <chrono>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <mutex>
#include <string>
#include <vector>

namespace fs = std::filesystem;

struct rt_session {
    rt_session(lt::settings_pack const &pack, std::string dir) : ses(pack), resume_dir(std::move(dir)) {}
    lt::session ses;
    std::string resume_dir;
    std::mutex lock;  // serialises rt_* calls that read or change torrents
};

static void set_error(char *error, size_t len, std::string const &message) {
    if (!error || len == 0) return;
    std::strncpy(error, message.c_str(), len - 1);
    error[len - 1] = '\0';
}

static std::string id_of(lt::info_hash_t const &hashes) {
    // v1 hash, or the truncated v2 hash for v2-only torrents (find_torrent accepts both).
    std::string const raw = hashes.has_v1() ? hashes.v1.to_string() : hashes.v2.to_string().substr(0, 20);
    return lt::aux::to_hex(raw);
}

static lt::torrent_handle find(rt_session *s, const char *torrent_id) {
    if (!torrent_id || std::strlen(torrent_id) != 40) return {};
    lt::sha1_hash hash;
    if (!lt::aux::from_hex({torrent_id, 40}, hash.data())) return {};
    return s->ses.find_torrent(hash);
}

// Minerva's folder torrents are far bigger than libtorrent's defaults allow (10 MB, 2M pieces):
// Redump PlayStation 2 alone is 24 MB.
// ponytail: fixed ceiling, raise it if Minerva ships a torrent over 256 MB.
static lt::load_torrent_limits torrent_limits() {
    lt::load_torrent_limits limits;
    limits.max_buffer_size = 256 * 1024 * 1024;
    limits.max_pieces = 0x2000000;
    limits.max_decode_tokens = 30000000;
    return limits;
}

static void apply_interfaces(lt::settings_pack &pack, const char *listen, const char *outgoing) {
    pack.set_str(lt::settings_pack::listen_interfaces, (listen && *listen) ? listen : "0.0.0.0:6881,[::]:6881");
    pack.set_str(lt::settings_pack::outgoing_interfaces, (outgoing && *outgoing) ? outgoing : "");
}

rt_session *rt_session_create(const char *resume_dir, const char *listen, const char *outgoing) {
    try {
        lt::settings_pack pack;
        pack.set_str(lt::settings_pack::user_agent, "Relic/0.1");
        pack.set_int(lt::settings_pack::alert_mask, lt::alert_category::error | lt::alert_category::storage);
        apply_interfaces(pack, listen, outgoing);
        auto *s = new rt_session(pack, resume_dir ? resume_dir : "");

        if (!s->resume_dir.empty() && fs::is_directory(s->resume_dir)) {
            for (auto const &entry : fs::directory_iterator(s->resume_dir)) {
                if (entry.path().extension() != ".resume") continue;
                std::ifstream in(entry.path(), std::ios::binary);
                std::vector<char> buf((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
                lt::error_code ec;
                auto atp = lt::read_resume_data(buf, ec, torrent_limits());
                if (!ec) s->ses.async_add_torrent(std::move(atp));
            }
        }
        return s;
    } catch (...) {
        return nullptr;
    }
}

void rt_session_destroy(rt_session *session) { delete session; }

void rt_set_interfaces(rt_session *session, const char *listen, const char *outgoing) {
    lt::settings_pack pack;
    apply_interfaces(pack, listen, outgoing);
    session->ses.apply_settings(std::move(pack));
}

void rt_set_session_paused(rt_session *session, int paused) {
    if (paused) session->ses.pause();
    else session->ses.resume();
}

void rt_set_rate_limits(rt_session *session, int download, int upload) {
    lt::settings_pack pack;
    pack.set_int(lt::settings_pack::download_rate_limit, download);
    pack.set_int(lt::settings_pack::upload_rate_limit, upload);
    session->ses.apply_settings(std::move(pack));
}

int rt_file_index(const char *torrent_path, const char *relative_path, char *error, size_t error_len) {
    try {
        auto const atp = lt::load_torrent_file(torrent_path, torrent_limits());
        auto const &files = atp.ti->layout();
        std::string const suffix = std::string("/") + relative_path;
        for (auto const i : files.file_range()) {
            std::string const path = files.file_path(i);
            if (path.size() >= suffix.size() && path.compare(path.size() - suffix.size(), suffix.size(), suffix) == 0)
                return static_cast<int>(i);
        }
        set_error(error, error_len, "file not found in torrent");
        return -1;
    } catch (std::exception const &e) {
        set_error(error, error_len, e.what());
        return -1;
    }
}

int rt_want_file(rt_session *session, const char *torrent_path, int file_index, const char *dest_path,
                 char *id_out, char *error, size_t error_len) {
    try {
        lt::add_torrent_params atp = lt::load_torrent_file(torrent_path, torrent_limits());
        int const count = atp.ti->layout().num_files();
        if (file_index < 0 || file_index >= count) {
            set_error(error, error_len, "file index out of range");
            return -1;
        }
        lt::file_index_t const index(file_index);
        std::string const id = id_of(atp.ti->info_hashes());
        std::lock_guard<std::mutex> guard(session->lock);

        if (auto h = find(session, id.c_str()); h.is_valid()) {
            h.rename_file(index, dest_path);
            h.file_priority(index, lt::default_priority);
            h.resume();
        } else {
            // Torrent data that isn't renamed lands in a hidden folder next to the first file.
            atp.save_path = (fs::path(dest_path).parent_path() / ".relic-parts").string();
            atp.file_priorities.assign(static_cast<size_t>(count), lt::dont_download);
            atp.file_priorities[static_cast<size_t>(file_index)] = lt::default_priority;
            atp.renamed_files[index] = dest_path;
            session->ses.add_torrent(std::move(atp));
        }
        std::strncpy(id_out, id.c_str(), 41);
        return 0;
    } catch (std::exception const &e) {
        set_error(error, error_len, e.what());
        return -1;
    }
}

int rt_unwant_file(rt_session *session, const char *torrent_id, int file_index) {
    std::lock_guard<std::mutex> guard(session->lock);
    auto h = find(session, torrent_id);
    if (!h.is_valid()) return -1;
    h.file_priority(lt::file_index_t(file_index), lt::dont_download);
    return 0;
}

int rt_rename_file(rt_session *session, const char *torrent_id, int file_index, const char *dest_path) {
    std::lock_guard<std::mutex> guard(session->lock);
    auto h = find(session, torrent_id);
    if (!h.is_valid()) return -1;
    h.rename_file(lt::file_index_t(file_index), dest_path);
    return 0;
}

int rt_get_file_progress(rt_session *session, const char *torrent_id, int file_index, int64_t *done, int64_t *size) {
    std::lock_guard<std::mutex> guard(session->lock);
    auto h = find(session, torrent_id);
    if (!h.is_valid()) return -1;
    auto ti = h.torrent_file();
    if (!ti || file_index < 0 || file_index >= ti->layout().num_files()) return -1;
    std::vector<std::int64_t> progress;
    h.file_progress(progress);  // byte-level, so small files on big pieces still show progress
    *done = progress[static_cast<size_t>(file_index)];
    *size = ti->layout().file_size(lt::file_index_t(file_index));
    return 0;
}

int rt_get_status(rt_session *session, const char *torrent_id, rt_status *out) {
    std::lock_guard<std::mutex> guard(session->lock);
    auto h = find(session, torrent_id);
    if (!h.is_valid()) return -1;
    auto const st = h.status();
    out->total_done = st.total_wanted_done;
    out->uploaded = st.all_time_upload;
    out->download_rate = st.download_payload_rate;
    out->upload_rate = st.upload_payload_rate;
    out->peers = st.num_peers;
    out->seeds = st.num_seeds;
    out->paused = (st.flags & lt::torrent_flags::paused) ? 1 : 0;
    out->error = st.errc ? 1 : 0;
    return 0;
}

int rt_set_torrent_paused(rt_session *session, const char *torrent_id, int paused) {
    std::lock_guard<std::mutex> guard(session->lock);
    auto h = find(session, torrent_id);
    if (!h.is_valid()) return -1;
    if (paused) {
        h.unset_flags(lt::torrent_flags::auto_managed);
        h.pause(lt::torrent_handle::graceful_pause);
    } else {
        h.resume();
    }
    return 0;
}

int rt_remove_torrent(rt_session *session, const char *torrent_id) {
    std::lock_guard<std::mutex> guard(session->lock);
    auto h = find(session, torrent_id);
    if (!h.is_valid()) return -1;
    session->ses.remove_torrent(h);
    std::error_code ec;
    fs::remove(fs::path(session->resume_dir) / (std::string(torrent_id) + ".resume"), ec);
    return 0;
}

int rt_save_resume(rt_session *session, int timeout_ms) {
    if (session->resume_dir.empty()) return 0;
    std::lock_guard<std::mutex> guard(session->lock);
    std::error_code ec;
    fs::create_directories(session->resume_dir, ec);

    auto const torrents = session->ses.get_torrents();
    int pending = 0;
    for (auto const &h : torrents) {
        h.save_resume_data(lt::torrent_handle::save_info_dict);
        ++pending;
    }

    int written = 0;
    auto const deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout_ms);
    while (pending > 0 && std::chrono::steady_clock::now() < deadline) {
        session->ses.wait_for_alert(std::chrono::milliseconds(100));
        std::vector<lt::alert *> alerts;
        session->ses.pop_alerts(&alerts);
        for (auto *a : alerts) {
            if (auto *rd = lt::alert_cast<lt::save_resume_data_alert>(a)) {
                --pending;
                auto const buf = lt::write_resume_data_buf(rd->params);
                auto const path = fs::path(session->resume_dir) / (id_of(rd->params.info_hashes) + ".resume");
                std::ofstream out(path, std::ios::binary | std::ios::trunc);
                out.write(buf.data(), static_cast<std::streamsize>(buf.size()));
                if (out) ++written;
            } else if (lt::alert_cast<lt::save_resume_data_failed_alert>(a)) {
                --pending;
            }
        }
    }
    return written;
}
