// Port of blend2d/support/algorithm_p.h: lower_bound(), binary searches,
// insertion sort and quick sort.
//
// Upstream compares with `operator<`/`operator<=`; the port takes the
// comparison as a function where needed. [blCompareAscending] and
// [blCompareDescending] are `bl::CompareOp<SortOrder>` for `num` values
// (they use `<`/`>` like C++, so NaN behaves as upstream).

import '../core/api.dart' show blSizeMax;

/// `bl::lower_bound(data, size, value, pred)` - [pred] is `a < value`.
int lowerBoundBy<T, V>(
    List<T> data, int size, V value, bool Function(T a, V b) pred,
    [int offset = 0]) {
  int index = 0;
  while (size != 0) {
    final int half = size ~/ 2;
    int middle = index + half;
    final bool b = pred(data[offset + middle], value);

    size -= half + (b ? 1 : 0);
    middle++;

    if (b) {
      index = middle;
    } else {
      size = half;
    }
  }
  return index;
}

/// `bl::lower_bound(data, size, value)` for `num` values.
int lowerBound<T extends num>(List<T> data, int size, T value,
        [int offset = 0]) =>
    lowerBoundBy<T, T>(data, size, value, (T a, T b) => a < b, offset);

/// `bl::binary_search()` - returns `SIZE_MAX` ([blSizeMax]) if not found.
int binarySearch<T extends num>(List<T> array, int size, T value) {
  if (size == 0) return blSizeMax;

  int base = 0;
  int half;
  while ((half = size ~/ 2) != 0) {
    final int middle = base + half;
    size -= half;
    if (array[middle] <= value) base = middle;
  }

  return array[base] == value ? base : blSizeMax;
}

/// `bl::binary_search_closest_first()`.
int binarySearchClosestFirst<T extends num>(List<T> array, int size, T value) {
  if (size == 0) return 0;

  int base = 0;
  int half;
  while ((half = size ~/ 2) != 0) {
    final int middle = base + half;
    size -= half;
    if (array[middle] < value) base = middle;
  }

  if (array[base] < value) base++;
  return base;
}

/// `bl::binary_search_closest_last()`.
int binarySearchClosestLast<T extends num>(List<T> array, int size, T value) {
  if (size == 0) return 0;

  int base = 0;
  int half;
  while ((half = size ~/ 2) != 0) {
    final int middle = base + half;
    size -= half;
    if (array[middle] <= value) base = middle;
  }

  return base;
}

/// `bl::SortOrder`.
abstract final class SortOrder {
  static const int kAscending = 0;
  static const int kDescending = 1;
}

/// `bl::CompareOp<SortOrder::kAscending>`.
int blCompareAscending(num a, num b) => a < b
    ? -1
    : a > b
        ? 1
        : 0;

/// `bl::CompareOp<SortOrder::kDescending>`.
int blCompareDescending(num a, num b) => a < b
    ? 1
    : a > b
        ? -1
        : 0;

void _swap<T>(List<T> a, int i, int j) {
  final T t = a[i];
  a[i] = a[j];
  a[j] = t;
}

/// `bl::insertion_sort(base, size, cmp)` on `base[offset, offset + size)`.
void insertionSort<T>(List<T> base, int size, int Function(T a, T b) cmp,
    [int offset = 0]) {
  final int end = offset + size;
  for (int pm = offset + 1; pm < end; pm++) {
    for (int pl = pm; pl > offset && cmp(base[pl - 1], base[pl]) > 0; pl--) {
      _swap(base, pl - 1, pl);
    }
  }
}

/// `bl::quick_sort(base, size, cmp)` (`QuickSortImpl`: median of three,
/// insertion sort below 8 elements, explicit stack).
void quickSort<T>(List<T> data, int size, int Function(T a, T b) cmp,
    [int offset = 0]) {
  const int kStackSize = 64 * 2;
  const int kISortThreshold = 7;

  int base = offset;
  int end = offset + size;
  final List<int> stack = List<int>.filled(kStackSize, 0);
  int stackptr = 0;

  for (;;) {
    if (end - base > kISortThreshold) {
      int pi = base + 1;
      int pj = end - 1;
      _swap(data, base + (end - base) ~/ 2, base);

      if (cmp(data[pi], data[pj]) > 0) _swap(data, pi, pj);
      if (cmp(data[base], data[pj]) > 0) _swap(data, base, pj);
      if (cmp(data[pi], data[base]) > 0) _swap(data, pi, base);

      for (;;) {
        // Move `i` right until `*i >= pivot`.
        while (pi < pj && cmp(data[++pi], data[base]) < 0) {}
        // Move `j` left until `*j <= pivot`.
        while (pj > base && cmp(data[--pj], data[base]) > 0) {}

        if (pi > pj) break;
        _swap(data, pi, pj);
      }

      _swap(data, base, pj);

      if (pj - base > end - pi) {
        stack[stackptr++] = base;
        stack[stackptr++] = pj;
        base = pi;
      } else {
        stack[stackptr++] = pi;
        stack[stackptr++] = end;
        end = pj;
      }
      assert(stackptr <= kStackSize);
    } else {
      insertionSort(data, end - base, cmp, base);
      if (stackptr == 0) break;
      end = stack[--stackptr];
      base = stack[--stackptr];
    }
  }
}
