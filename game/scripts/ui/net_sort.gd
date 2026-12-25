extends RefCounted
## List<T>.Sort() van .NET (Mono/IL2CPP: ArraySortHelper.IntrospectiveSort) [B] referencesource: introsort met
## insertion sort tot 16 stuks, mediaan-van-drie als spil, heapsort na de diepte 2 x FloorLog2(capaciteit).
## Niet stabiel: bij gelijke sleutels hangt de volgorde af van de invoer en van dit algoritme. Door hetzelfde algoritme
## na te doen komt de volgorde precies uit zoals in het spel (getoetst: personages, wapens en items van het
## Unlocks-scherm tegen de dump unl_*, 16-10-2026) [M].
## `cmp(a, b) -> int` (< 0, 0, > 0). `capacity` = de lengte van de interne array van de List (ToList zonder ICollection:
## 4, 8, 16, ... ; zie list_capacity).

static func sort(a: Array, cmp: Callable, capacity := -1) -> Array:
	var n := a.size()
	if n < 2:
		return a
	var cap := capacity if capacity > 0 else n
	_intro(a, 0, n - 1, 2 * _floor_log2(cap), cmp)
	return a


## List<T>(IEnumerable) zonder ICollection: Add per stuk, capaciteit 4 en dan steeds x2.
static func list_capacity(n: int) -> int:
	if n == 0:
		return 0
	var c := 4
	while c < n:
		c *= 2
	return c


## IntrospectiveSortUtilities.FloorLog2: aantal keer halveren tot 0 (eigenlijk floor(log2) + 1).
static func _floor_log2(n: int) -> int:
	var r := 0
	while n >= 1:
		r += 1
		n = n / 2
	return r


static func _swap_if_greater(a: Array, cmp: Callable, i: int, j: int) -> void:
	if i != j and int(cmp.call(a[i], a[j])) > 0:
		var t: Variant = a[i]
		a[i] = a[j]
		a[j] = t


static func _intro(a: Array, lo: int, hi: int, depth: int, cmp: Callable) -> void:
	while hi > lo:
		var size := hi - lo + 1
		if size <= 16:
			if size == 1:
				return
			if size == 2:
				_swap_if_greater(a, cmp, lo, hi)
				return
			if size == 3:
				_swap_if_greater(a, cmp, lo, hi - 1)
				_swap_if_greater(a, cmp, lo, hi)
				_swap_if_greater(a, cmp, hi - 1, hi)
				return
			_insertion(a, lo, hi, cmp)
			return
		if depth == 0:
			_heapsort(a, lo, hi, cmp)
			return
		depth -= 1
		var p := _partition(a, lo, hi, cmp)
		_intro(a, p + 1, hi, depth, cmp)
		hi = p - 1


static func _partition(a: Array, lo: int, hi: int, cmp: Callable) -> int:
	var mid := lo + ((hi - lo) >> 1)
	_swap_if_greater(a, cmp, lo, mid)
	_swap_if_greater(a, cmp, lo, hi)
	_swap_if_greater(a, cmp, mid, hi)
	var pivot: Variant = a[mid]
	var t: Variant = a[mid]
	a[mid] = a[hi - 1]
	a[hi - 1] = t
	var left := lo
	var right := hi - 1
	while left < right:
		left += 1
		while int(cmp.call(a[left], pivot)) < 0:
			left += 1
		right -= 1
		while int(cmp.call(pivot, a[right])) < 0:
			right -= 1
		if left >= right:
			break
		t = a[left]
		a[left] = a[right]
		a[right] = t
	t = a[left]
	a[left] = a[hi - 1]
	a[hi - 1] = t
	return left


static func _insertion(a: Array, lo: int, hi: int, cmp: Callable) -> void:
	for i in range(lo, hi):
		var j := i
		var t: Variant = a[i + 1]
		while j >= lo and int(cmp.call(t, a[j])) < 0:
			a[j + 1] = a[j]
			j -= 1
		a[j + 1] = t


static func _heapsort(a: Array, lo: int, hi: int, cmp: Callable) -> void:
	var n := hi - lo + 1
	for i in range(n / 2, 0, -1):
		_down_heap(a, i, n, lo, cmp)
	for i in range(n, 1, -1):
		var t: Variant = a[lo]
		a[lo] = a[lo + i - 1]
		a[lo + i - 1] = t
		_down_heap(a, 1, i - 1, lo, cmp)


static func _down_heap(a: Array, i: int, n: int, lo: int, cmp: Callable) -> void:
	var d: Variant = a[lo + i - 1]
	while i <= n / 2:
		var child := 2 * i
		if child < n and int(cmp.call(a[lo + child - 1], a[lo + child])) < 0:
			child += 1
		if not int(cmp.call(d, a[lo + child - 1])) < 0:
			break
		a[lo + i - 1] = a[lo + child - 1]
		i = child
	a[lo + i - 1] = d


## Comparer<int>.Default: -1, 0 of 1.
static func cmp_int(x: int, y: int) -> int:
	return -1 if x < y else (1 if x > y else 0)
