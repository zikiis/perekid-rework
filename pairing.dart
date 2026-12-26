import 'storage.dart';
import 'util.dart';

enum PairingMode { receive, send }

enum PairOutcome { ok, wrong, expired, used, locked }

/// Один показанный на экране код (6 цифр) и секрет для QR. Одноразовый.
class PairingSlot {
  PairingSlot(this.mode, this.content, Duration ttl)
      : code = randomCode(),
        secret = randomHex(16),
        expiresAt = DateTime.now().add(ttl);

  final PairingMode mode;
  final Outgoing? content;
  final String code;
  final String secret;
  final DateTime expiresAt;
  int attempts = 0;
  bool consumed = false;

  bool get expired => !DateTime.now().isBefore(expiresAt);

  Duration get remaining {
    final left = expiresAt.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }
}

class PairCheck {
  const PairCheck(this.outcome, [this.slot]);
  final PairOutcome outcome;
  final PairingSlot? slot;
}

class PairingManager {
  static const int maxAttempts = 5;

  PairingSlot? current;
  final Set<String> _used = {};
  final Map<String, List<DateTime>> _failures = {};

  PairingSlot open(PairingMode mode,
      {Outgoing? content, Duration ttl = const Duration(minutes: 5)}) {
    final slot = PairingSlot(mode, content, ttl);
    current = slot;
    return slot;
  }

  void close(PairingSlot slot) {
    if (identical(current, slot)) current = null;
  }

  bool expireIfNeeded() {
    if (current?.expired ?? false) {
      current = null;
      return true;
    }
    return false;
  }

  PairCheck check({String? code, String? secret, required String address}) {
    final now = DateTime.now();
    final failures = _failures.putIfAbsent(address, () => <DateTime>[]);
    failures.removeWhere((t) => now.difference(t) > const Duration(minutes: 1));
    if (failures.length >= 10) return const PairCheck(PairOutcome.locked);

    final slot = current;
    if ((code != null && slot?.code != code && _used.contains(code)) ||
        (secret != null && _used.contains(secret))) {
      return const PairCheck(PairOutcome.used);
    }
    if (slot == null) {
      failures.add(now);
      return const PairCheck(PairOutcome.wrong);
    }
    if (slot.expired) {
      current = null;
      return const PairCheck(PairOutcome.expired);
    }
    final matches = (code != null && sameSecret(code, slot.code)) ||
        (secret != null && sameSecret(secret, slot.secret));
    if (!matches) {
      failures.add(now);
      slot.attempts++;
      if (slot.attempts >= maxAttempts) {
        current = null;
        return const PairCheck(PairOutcome.locked);
      }
      return const PairCheck(PairOutcome.wrong);
    }
    _used.addAll([slot.code, slot.secret]);
    slot.consumed = true;
    current = null;
    return PairCheck(PairOutcome.ok, slot);
  }
}
