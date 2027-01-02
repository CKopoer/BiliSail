import 'dart:async';
import 'dart:io';

/// Ephemeral scope for recent route observations. Never persist interface data.
Future<int?> playbackNetworkFingerprint() async {
  try {
    final interfaces = await NetworkInterface.list().timeout(
      const Duration(seconds: 1),
    );
    final addresses = [
      for (final interface in interfaces)
        for (final address in interface.addresses)
          (interface.index, address.address).hashCode,
    ]..sort();
    return addresses.isEmpty ? null : Object.hashAll(addresses);
  } on IOException {
    return null;
  } on TimeoutException {
    return null;
  } on UnsupportedError {
    return null;
  }
}
