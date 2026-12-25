#pragma once

#include <stddef.h>
#include <stdint.h>

// config.txt pack_shared_fd, pack_cache_kb, pack_miss_sd (see config.h); before the mount
void asset_pack_set_options(int shared_fd, int cache_kb, int miss_sd);
int asset_pack_open_existing(const char *root);
int asset_pack_loose_assets(void);   // 1: <root>/assets holds more than project.binary
int asset_pack_miss_is_final(void);  // 1: a file the pack lacks does not exist (no SD lookup)
// small packed asset from RAM (read once); NULL when not cached (see asset_pack.c)
const void *asset_pack_cached(const char *path, uint64_t *size);
size_t asset_pack_cache_used(void);
int asset_pack_build(const char *assets_root, const char *root);
int asset_pack_stale(const char *assets_root, const char *root);
int asset_pack_active(void);
int asset_pack_legacy_names(void); // 1: mounted pack uses the old cut names (asset_pack.c)
const char *asset_pack_error(void);

int asset_pack_stat_path(const char *path, uint64_t *size, uint64_t *ino);
int asset_pack_stat_path_info(const char *path, uint64_t *size, uint64_t *ino,
                              int *directory);
int asset_pack_stat_relative(const char *path, uint64_t *size, uint64_t *ino);
int asset_pack_open_path(const char *path);
int asset_pack_dup_fd(int fd);
int asset_pack_dup2_fd(int fd, int target);
int asset_pack_fd_is(int fd);
long asset_pack_read_fd(int fd, void *buffer, size_t count);
long asset_pack_pread_fd(int fd, void *buffer, size_t count, long offset);
long asset_pack_lseek_fd(int fd, long offset, int whence);
int asset_pack_fstat_fd(int fd, uint64_t *size, uint64_t *ino, int *directory);
int asset_pack_close_fd(int fd);

int asset_pack_read_all_path(const char *path, void **data, size_t *size);
int asset_pack_read_all_relative(const char *path, void **data, size_t *size);
size_t asset_pack_entry_count(void);
const char *asset_pack_entry_path(size_t index);

void *asset_pack_opendir_path(const char *path);
int asset_pack_dir_is(const void *dir);
const char *asset_pack_readdir_path(void *dir, uint8_t *type, uint64_t *ino);
int asset_pack_closedir_path(void *dir);
