// Port of blend2d/support/arenahashmap_p.h and arenahashmap.cpp
// (bl::ArenaHashMapNode, bl::ArenaHashMapBase, bl::ArenaHashMap<NodeT>).
//
// Nodes are Dart objects linked through [ArenaHashMapNode.hashNext] and the
// bucket array is a `List`, so the arena allocator is not needed (upstream
// releases the bucket array to it). The order of nodes in a bucket - which
// decides the order in which lookups visit them - is the same as upstream:
// insertion prepends to the chain and rehashing moves the nodes bucket by
// bucket, prepending each one to its new chain.
//
// `_calc_mod()` uses the 64-bit variant (reciprocal multiplication and a
// shift by 32..63): `hash * rcp` is below 2^64, so the wrapped Dart product
// shifted with `>>>` is exact on every host. Upstream falls back to a
// degraded table when the bucket array can't be allocated; Dart allocation
// doesn't fail, so that path doesn't exist here.

import 'dart:typed_data';

/// `bl::ArenaHashMapNode`.
class ArenaHashMapNode {
  /// `_hash_next` - next node in the chain, null if it terminates the chain.
  ArenaHashMapNode? hashNext;

  /// `_hash_code` - precalculated hash-code of key.
  final int hashCodeValue;

  /// `_custom_data`.
  int customData;

  ArenaHashMapNode([this.hashCodeValue = 0, this.customData = 0]);
}

/// `bl::ArenaHashMap<NodeT>::get()` key concept (`hash_code()` and
/// `matches()`).
abstract interface class ArenaHashMapKey<NodeT extends ArenaHashMapNode> {
  int get hashCodeValue;
  bool matches(NodeT node);
}

/// `bl::ArenaHashMapBase` + `bl::ArenaHashMap<NodeT>`.
class ArenaHashMap<NodeT extends ArenaHashMapNode> {
  /// `kNullCount`.
  static const int kNullCount = 2;

  /// `kNullGrow`.
  static const int kNullGrow = 1;

  /// `kNullRcpValue`.
  static const int kNullRcpValue = 2147483648;

  /// `kNullRcpShift` (64-bit).
  static const int kNullRcpShift = 32;

  /// `_data` - buckets data.
  List<ArenaHashMapNode?> _data =
      List<ArenaHashMapNode?>.filled(kNullCount, null);

  /// `_size` - count of records inserted into the hash table.
  int _size = 0;

  /// `_bucket_count` - count of hash buckets.
  int _bucketCount = kNullCount;

  /// `_bucket_grow` - when buckets array should grow (only checked after
  /// insertion).
  int _bucketGrow = kNullGrow;

  /// `_rcp_value` - reciprocal value of `_bucket_count`.
  int _rcpValue = kNullRcpValue;

  /// `_rcp_shift` - how many bits to shift right when hash is multiplied with
  /// `_rcp_value`.
  int _rcpShift = kNullRcpShift;

  /// `_prime_index` - prime value index in internal prime array.
  int _primeIndex = 0;

  ArenaHashMap();

  /// `reset()`.
  void reset() {
    _data = List<ArenaHashMapNode?>.filled(kNullCount, null);
    _size = 0;
    _bucketCount = kNullCount;
    _bucketGrow = kNullGrow;
    _rcpValue = kNullRcpValue;
    _rcpShift = kNullRcpShift;
    _primeIndex = 0;
  }

  bool get isEmpty => _size == 0;

  int get size => _size;

  int get bucketCount => _bucketCount;

  /// `_calc_mod()`.
  int _calcMod(int hash) {
    final int divided = ((hash * _rcpValue) >>> _rcpShift) & 0xFFFFFFFF;
    final int result = (hash - divided * _bucketCount) & 0xFFFFFFFF;
    assert(result < _bucketCount);
    return result;
  }

  /// `nodes_by_hash_code()`.
  NodeT? nodesByHashCode(int hashCode) => _data[_calcMod(hashCode)] as NodeT?;

  /// `get()`.
  NodeT? get(ArenaHashMapKey<NodeT> key) {
    NodeT? node = nodesByHashCode(key.hashCodeValue);
    while (node != null && !key.matches(node)) {
      node = node.hashNext as NodeT?;
    }
    return node;
  }

  /// `insert()`.
  void insert(NodeT node) => _insert(node);

  /// `remove()`.
  bool remove(NodeT node) => _remove(node);

  /// `for_each()`.
  void forEach(void Function(NodeT node) f) {
    final List<ArenaHashMapNode?> buckets = _data;
    final int bucketCount = _bucketCount;

    for (int i = 0; i < bucketCount; i++) {
      NodeT? node = buckets[i] as NodeT?;
      while (node != null) {
        final NodeT? next = node.hashNext as NodeT?;
        f(node);
        node = next;
      }
    }
  }

  /// `_rehash()`.
  void _rehash(int primeIndex) {
    assert(primeIndex < _primeShiftTable.length);

    final int newCount = _primeTable[primeIndex * 2];
    final List<ArenaHashMapNode?> newData =
        List<ArenaHashMapNode?>.filled(newCount, null);

    final List<ArenaHashMapNode?> oldData = _data;
    final int oldCount = _bucketCount;

    // 92.8% is the occupancy that causes rehashing.
    _data = newData;
    _bucketCount = newCount;
    _bucketGrow = (newCount * 13) ~/ 14;
    _rcpValue = _primeTable[primeIndex * 2 + 1];
    _rcpShift = _primeShiftTable[primeIndex];
    _primeIndex = primeIndex;

    for (int i = 0; i < oldCount; i++) {
      ArenaHashMapNode? node = oldData[i];
      while (node != null) {
        final ArenaHashMapNode? next = node.hashNext;
        final int hashMod = _calcMod(node.hashCodeValue);

        node.hashNext = newData[hashMod];
        newData[hashMod] = node;
        node = next;
      }
    }
  }

  /// `_insert()`.
  void _insert(ArenaHashMapNode node) {
    final int hashMod = _calcMod(node.hashCodeValue);
    final ArenaHashMapNode? next = _data[hashMod];

    node.hashNext = next;
    _data[hashMod] = node;

    if (++_size > _bucketGrow) {
      final int maxIndex = _primeShiftTable.length - 1;
      final int primeIndex =
          _primeIndex + 2 < maxIndex ? _primeIndex + 2 : maxIndex;
      if (primeIndex > _primeIndex) _rehash(primeIndex);
    }
  }

  /// `_remove()`.
  bool _remove(ArenaHashMapNode node) {
    final int hashMod = _calcMod(node.hashCodeValue);

    ArenaHashMapNode? prev;
    ArenaHashMapNode? p = _data[hashMod];

    while (p != null) {
      if (identical(p, node)) {
        if (prev == null) {
          _data[hashMod] = p.hashNext;
        } else {
          prev.hashNext = p.hashNext;
        }
        _size--;
        return true;
      }

      prev = p;
      p = p.hashNext;
    }

    return false;
  }
}

/// `bl_prime_number_table` (prime, rcp pairs) and `bl_prime_shift_table`
/// (64-bit shifts) - `BLEND2D_POPULATE_PRIMES`.
final Uint32List _primeTable = Uint32List.fromList(const <int>[
  2, 0x80000000, // >> 32
  11, 0xBA2E8BA3, // >> 35
  29, 0x8D3DCB09, // >> 36
  41, 0xC7CE0C7D, // >> 37
  59, 0x8AD8F2FC, // >> 37
  83, 0xC565C87C, // >> 38
  131, 0xFA232CF3, // >> 39
  191, 0xAB8F69E3, // >> 39
  269, 0xF3A0D52D, // >> 40
  383, 0xAB1CBDD4, // >> 40
  541, 0xF246FACC, // >> 41
  757, 0xAD2589A4, // >> 41
  1061, 0xF7129426, // >> 42
  1499, 0xAEE116B7, // >> 42
  2099, 0xF9C7A737, // >> 43
  2939, 0xB263D25C, // >> 43
  4111, 0xFF10E02E, // >> 44
  5779, 0xB5722823, // >> 44
  8087, 0x81A97405, // >> 44
  11321, 0xB93E91DB, // >> 45
  15859, 0x843CC26B, // >> 45
  22189, 0xBD06B9EA, // >> 46
  31051, 0x8713F186, // >> 46
  43451, 0xC10F1CB9, // >> 47
  60869, 0x89D06A86, // >> 47
  85159, 0xC502AF3B, // >> 48
  102107, 0xA44F65AE, // >> 48
  122449, 0x89038F77, // >> 48
  146819, 0xE48AF7E9, // >> 49
  176041, 0xBE9B145B, // >> 49
  211073, 0x9EF882BA, // >> 49
  253081, 0x849571AB, // >> 49
  303469, 0xDD239C97, // >> 50
  363887, 0xB86C196D, // >> 50
  436307, 0x99CFA4E9, // >> 50
  523177, 0x804595C0, // >> 50
  627293, 0xD5F69FCF, // >> 51
  752177, 0xB27063BA, // >> 51
  901891, 0x94D170AC, // >> 51
  1081369, 0xF83C9767, // >> 52
  1296563, 0xCF09435D, // >> 52
  1554583, 0xACAC7198, // >> 52
  1863971, 0x90033EE3, // >> 52
  2234923, 0xF0380EBD, // >> 53
  2679673, 0xC859731E, // >> 53
  3212927, 0xA718DE27, // >> 53
  3852301, 0x8B5D1B4B, // >> 53
  4618921, 0xE8774804, // >> 54
  5076199, 0xD386574E, // >> 54
  5578757, 0xC0783FE1, // >> 54
  6131057, 0xAF21B08F, // >> 54
  6738031, 0x9F5AFD6E, // >> 54
  7405163, 0x90FFC3B9, // >> 54
  8138279, 0x83EFECFC, // >> 54
  8943971, 0xF01AA2EF, // >> 55
  9829447, 0xDA7979B2, // >> 55
  10802581, 0xC6CB2771, // >> 55
  11872037, 0xB4E2C7DD, // >> 55
  13047407, 0xA4974124, // >> 55
  14339107, 0x95C39CF1, // >> 55
  15758737, 0x8845C763, // >> 55
  17318867, 0xF7FE593F, // >> 56
  19033439, 0xE1A75D93, // >> 56
  20917763, 0xCD5389B3, // >> 56
  22988621, 0xBAD4841A, // >> 56
  25264543, 0xA9FFF2FF, // >> 56
  27765763, 0x9AAF8BF3, // >> 56
  30514607, 0x8CC04E18, // >> 56
  33535561, 0x80127068, // >> 56
  36855587, 0xE911F0BB, // >> 57
  38661533, 0xDE2ED7BE, // >> 57
  40555961, 0xD3CDF2FD, // >> 57
  42543269, 0xC9E9196C, // >> 57
  44627909, 0xC07A9EB6, // >> 57
  46814687, 0xB77CEF65, // >> 57
  49108607, 0xAEEAC65C, // >> 57
  51514987, 0xA6BF0EF0, // >> 57
  54039263, 0x9EF510B5, // >> 57
  56687207, 0x97883B42, // >> 57
  59464897, 0x907430ED, // >> 57
  62378699, 0x89B4CA91, // >> 57
  65435273, 0x83461568, // >> 57
  68641607, 0xFA489AA8, // >> 58
  72005051, 0xEE97B1C5, // >> 58
  75533323, 0xE3729293, // >> 58
  79234469, 0xD8D2BBA3, // >> 58
  83116967, 0xCEB1F196, // >> 58
  87189709, 0xC50A4426, // >> 58
  91462061, 0xBBD6052B, // >> 58
  95943737, 0xB30FD999, // >> 58
  100644991, 0xAAB29CED, // >> 58
  105576619, 0xA2B96421, // >> 58
  110749901, 0x9B1F8434, // >> 58
  116176651, 0x93E08B4A, // >> 58
  121869317, 0x8CF837E0, // >> 58
  127840913, 0x86627F01, // >> 58
  134105159, 0x801B8178, // >> 58
  140676353, 0xF43F294F, // >> 59
  147569509, 0xE8D67089, // >> 59
  154800449, 0xDDF6243C, // >> 59
  162385709, 0xD397E6AE, // >> 59
  170342629, 0xC9B5A65A, // >> 59
  178689419, 0xC0499865, // >> 59
  187445201, 0xB74E35FA, // >> 59
  196630033, 0xAEBE3AC1, // >> 59
  206264921, 0xA694A37F, // >> 59
  216371963, 0x9ECCA59F, // >> 59
  226974197, 0x9761B6AE, // >> 59
  238095983, 0x904F79A1, // >> 59
  249762697, 0x8991CD1F, // >> 59
  262001071, 0x8324BCA5, // >> 59
  274839137, 0xFA090732, // >> 60
  288306269, 0xEE5B16ED, // >> 60
  302433337, 0xE338CE49, // >> 60
  317252587, 0xD89BABC0, // >> 60
  374358107, 0xB790EF43, // >> 60
  441742621, 0x9B908414, // >> 60
  521256293, 0x83D596FA, // >> 60
  615082441, 0xDF72B16E, // >> 61
  725797313, 0xBD5CDB3B, // >> 61
  856440829, 0xA07A14E9, // >> 61
  1010600209, 0x87FF5289, // >> 61
  1192508257, 0xE6810540, // >> 62
  1407159797, 0xC357A480, // >> 62
  1660448617, 0xA58B5B4F, // >> 62
  1959329399, 0x8C4AB55F, // >> 62
  2312008693, 0xEDC86320, // >> 63
  2728170257, 0xC982C4D2, // >> 63
  3219240923, 0xAAC599B6, // >> 63
]);

final Uint8List _primeShiftTable = Uint8List.fromList(const <int>[
  32,
  35,
  36,
  37,
  37,
  38,
  39,
  39,
  40,
  40,
  41,
  41,
  42,
  42,
  43,
  43,
  44,
  44,
  44,
  45,
  45,
  46,
  46,
  47,
  47,
  48,
  48,
  48,
  49,
  49,
  49,
  49,
  50,
  50,
  50,
  50,
  51,
  51,
  51,
  52,
  52,
  52,
  52,
  53,
  53,
  53,
  53,
  54,
  54,
  54,
  54,
  54,
  54,
  54,
  55,
  55,
  55,
  55,
  55,
  55,
  55,
  56,
  56,
  56,
  56,
  56,
  56,
  56,
  56,
  57,
  57,
  57,
  57,
  57,
  57,
  57,
  57,
  57,
  57,
  57,
  57,
  57,
  58,
  58,
  58,
  58,
  58,
  58,
  58,
  58,
  58,
  58,
  58,
  58,
  58,
  58,
  58,
  59,
  59,
  59,
  59,
  59,
  59,
  59,
  59,
  59,
  59,
  59,
  59,
  59,
  59,
  60,
  60,
  60,
  60,
  60,
  60,
  60,
  61,
  61,
  61,
  61,
  62,
  62,
  62,
  62,
  63,
  63,
  63,
]);
