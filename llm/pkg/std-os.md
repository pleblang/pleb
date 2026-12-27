# `std/os`

Operating-system files, descriptors, environment variables, directories, and process metadata.

Verified laws (Lean 4.34.0 replayed): **6**

## Types
- `struct File` (L12): An open OS file handle.
- `struct FileInfo` (L19): Metadata for a file or directory.

## Functions
- `func o_rdonly() int` — Portable open flags (OR/add together when calling open_file).
- `func o_wronly() int`
- `func o_rdwr() int`
- `func o_creat() int`
- `func o_trunc() int`
- `func o_append() int`
- `func o_excl() int`
- `func seek_set() int` — Seek whence constants.
- `func seek_cur() int`
- `func seek_end() int`
- `func valid_whence(whence: int) bool` — Pure helper: returns true when whence is a valid seek origin (0, 1, or 2).
- `func valid_access_mode(flags: int) bool` — Pure helper: returns true when open access bits (low 2 bits) are valid (1, 2, or 3).
- `func clamp_read_chunk(n: int) int` — Pure helper: clamps read chunk size into [0, 1048576].
- `func open_file(file_path: str, flags: int, mode: int) (File, err)` — Opens a file with explicit portable flags and POSIX permissions mode (e.g. 420 = 0644).
- `func open(file_path: str) (File, err)` — Opens an existing file for reading.
- `func create(file_path: str) (File, err)` — Creates or truncates a file for reading and writing (mode 0644).
- `func read(file: &File, max_len: int) (list<byte>, err)` — Reads up to max_len bytes from an open File. Returns an empty list on EOF.
- `func read_all(file: &File) (list<byte>, err)` — Reads all remaining bytes from an open File until EOF.
- `func write(file: &File, data: list<byte>) (int, err)` — Writes data to an open File, returning the number of bytes written.
- `func write_all(file: &File, data: list<byte>) err` — Writes every byte of data to an open File.
- `func seek(file: &File, offset: int, whence: int) (int, err)` — Seeks to a new offset in an open File.
- `func close(file: &mut File) err` — Closes an open File descriptor.
- `func stat(file_path: str) (FileInfo, err)` — Returns FileInfo metadata for path.
- `func file_stat(file: &File) (FileInfo, err)` — Returns FileInfo metadata for an open File.
- `func read_file(file_path: str) (str, err)` — Reads an entire UTF-8 text file.
- `func read_bytes(file_path: str) (list<byte>, err)` — Reads an entire file as raw bytes.
- `func write_file(file_path: str, content: str) err` — Writes UTF-8 text to a file (creating or truncating it).
- `func write_bytes(file_path: str, data: list<byte>) err` — Writes raw bytes to a file (creating or truncating it).
- `func remove(file_path: str) err` — Removes a file.
- `func rename(from: str, to: str) err` — Atomically renames or replaces a file.
- `func exists(file_path: str) bool` — Returns true when path exists.
- `func mkdir(dir_path: str) err` — Creates a single directory.
- `func mkdir_all(dir_path: str) err` — Creates a directory along with any missing parent directories.
- `func read_dir(dir_path: str) (list<str>, err)` — Lists the sorted entry names inside a directory.
- `func walk(root: str) (list<str>, err)` — Recursively walks a directory tree iteratively, returning all discovered file and directory paths.
- `func remove_all(target: str) err` — Recursively removes a file or directory tree.
- `func getenv(name: str) (opt<str>, err)` — Looks up an environment variable by name.
- `func getenv_or(name: str, fallback: str) str` — Looks up an environment variable, returning fallback if unset or unreadable.
- `func environ() (list<str>, err)` — Returns all environment variables as "KEY=VALUE" entries.
- `func temp_dir() str` — Returns the system temporary directory.
- `func temp_file(prefix: str) (File, err)` — Creates a unique temporary file in temp_dir() with the given filename prefix.
- `func getwd() (str, err)` — Returns the current working directory.
- `func chdir(dir_path: str) err` — Changes the current working directory.
- `func getpid() int` — Returns the current OS process ID.
- `func args() (list<str>, err)` — Returns command-line arguments after the executable name.
- `func exit(code: int) err` — Terminates the current process with exit status code (0..255).

## Verified Laws
- `law seek_constants_valid` (L315)
- `law open_access_modes_valid` (L323)
- `law open_flags_preserve_access` (L331)
- `law clamp_read_chunk_bounds` (L340)
- `law clamp_read_chunk_idempotent` (L357)
- `law valid_whence_rejects_negative` (L374)
