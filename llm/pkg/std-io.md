# `std/io`

## Functions
- `func print(text: str) err`
- `func eprint(text: str) err`
- `func input() (str, err)`
- `func read_file(path: str) (str, err)`
- `func read_bytes(path: str) (list<byte>, err)`
- `func write_file(path: str, content: str) err`
- `func create_bytes(path: str, content: list<byte>) err`
- `func create_executable(path: str, content: list<byte>) err`
- `func append_file(path: str, content: str) err`
- `func exists(path: str) bool`
- `func canonical_file(path: str) (opt<str>, err)`
- `func remove(path: str) err`
- `func rename(from: str, to: str) err`
- `func create_dir(path: str) err`
- `func remove_dir(path: str) err`
- `func list_dir(path: str) (list<str>, err)`
- `func kind(path: str, follow: bool) str`
