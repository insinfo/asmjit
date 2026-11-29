// Port of blend2d/support/algorithm_test.cpp.

import 'package:asmjit/src/blend2d/core/api.dart' show blSizeMax;
import 'package:asmjit/src/blend2d/support/algorithm.dart';
import 'package:test/test.dart';

void main() {
  test('lower_bound', () {
    const List<int> arr = <int>[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12];
    expect(lowerBound(arr, 0, 0), 0);
    expect(lowerBound(arr, arr.length, -11000), 0);
    expect(lowerBound(arr, arr.length, 0), 0);
    expect(lowerBound(arr, arr.length, 1), 1);
    expect(lowerBound(arr, arr.length, 2), 2);
    expect(lowerBound(arr, arr.length, 3), 3);
    expect(lowerBound(arr, arr.length, 4), 4);
    expect(lowerBound(arr, arr.length, 5), 5);
    expect(lowerBound(arr, arr.length, 6), 6);
    expect(lowerBound(arr, arr.length, 10), 10);
    expect(lowerBound(arr, arr.length, 11), 11);
    expect(lowerBound(arr, arr.length, 12), 11);
    expect(lowerBound(arr, arr.length, 11000), arr.length);
  });

  test('quick_sort / insertion_sort - predefined arrays', () {
    const List<int> ref = <int>[-4, -2, -1, 0, 1, 9, 12, 13, 14, 19, 22];
    final List<int> arr1 = <int>[0, 1, -1, 19, 22, 14, -4, 9, 12, 13, -2];
    final List<int> arr2 = List<int>.of(arr1);
    insertionSort<int>(arr1, arr1.length, blCompareAscending);
    quickSort<int>(arr2, arr2.length, blCompareAscending);
    expect(arr1, ref);
    expect(arr2, ref);
  });

  test('quick_sort / insertion_sort - artificial arrays', () {
    for (int size = 2; size < 200; size++) {
      final List<int> arr1 = List<int>.generate(size, (int i) => size - 1 - i);
      final List<int> arr2 = List<int>.generate(size, (int i) => size - 1 - i);
      final List<int> ref = List<int>.generate(size, (int i) => i);
      insertionSort<int>(arr1, size, blCompareAscending);
      quickSort<int>(arr2, size, blCompareAscending);
      expect(arr1, ref);
      expect(arr2, ref);
    }
  });

  test('quick_sort / insertion_sort - unstable compare function', () {
    final List<double> arr1 = <double>[1.0, 0.0, 3.0, -1.0, double.nan];
    final List<double> arr2 = List<double>.of(arr1);
    // Upstream doesn't check the result (the NaN position is undefined).
    insertionSort<double>(arr1, arr1.length, blCompareAscending);
    quickSort<double>(arr2, arr2.length, blCompareAscending);
  });

  test('binary_search', () {
    const List<int> arr = <int>[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
    for (int size = arr.length; size > 0; size--) {
      for (int i = 0; i < size; i++) {
        final int value = arr[i];
        expect(binarySearch(arr, size, value), i);
        expect(binarySearchClosestFirst(arr, size, value), i);
        expect(binarySearchClosestLast(arr, size, value), i);
      }
    }
    expect(binarySearch(arr, arr.length, 42), blSizeMax);
    expect(binarySearch(arr, 0, 0), blSizeMax);
  });
}
