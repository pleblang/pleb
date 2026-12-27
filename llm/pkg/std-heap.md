# `std/heap`

Binary min-heap and keyed priority queue.

Verified laws (Lean 4.34.0 replayed): **8**

## Types
- `struct MinHeap` (L4): Binary min-heap of integers.
- `struct PriorityQueue` (L9): Min-priority queue mapping integer priorities to string payloads.

## Functions
- `func parent_idx(i: int) int` — Pure helper: parent index of node i in a 0-indexed binary heap.
- `func left_child(i: int) int` — Pure helper: left child index of node i in a 0-indexed binary heap.
- `func right_child(i: int) int` — Pure helper: right child index of node i in a 0-indexed binary heap.
- `func new_min() MinHeap` — Creates an empty integer min-heap.
- `func len(h: &MinHeap) int` — Returns the number of elements in the heap.
- `func is_empty(h: &MinHeap) bool` — Returns true when the heap has no elements.
- `func peek(h: &MinHeap) opt<int>` — Returns the smallest element without removing it.
- `func push(h: &mut MinHeap, value: int)` — Inserts value into the min-heap in O(log n) time.
- `func pop(h: &mut MinHeap) opt<int>` — Removes and returns the smallest element in O(log n) time.
- `func pq_new() PriorityQueue` — Creates an empty keyed priority queue.
- `func pq_len(q: &PriorityQueue) int` — Returns the number of items in the priority queue.
- `func pq_push(q: &mut PriorityQueue, priority: int, value: str)` — Inserts (priority, value) into the priority queue.
- `func pq_pop(q: &mut PriorityQueue) opt<(int, str)>` — Removes and returns the lowest-priority (priority, value) entry.

## Verified Laws
- `law parent_of_root_is_zero` (L155)
- `law parent_of_negative_is_zero` (L162)
- `law parent_of_children_samples` (L174)
- `law left_child_lt_right_child` (L184)
- `law left_child_formula` (L191)
- `law right_child_formula` (L198)
- `law root_children_indices` (L205)
- `law child_step_samples` (L213)
