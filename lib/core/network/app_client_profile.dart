import 'package:bili_api/bili_api.dart';

import '../../domain/app_client_kind.dart';

extension AppClientProfile on AppClientKind? {
  // Older secure sessions did not record the issuing client. Keep their
  // previous request behavior without claiming they were issued for phones.
  ApiAppProfile get apiProfile => switch (this) {
    AppClientKind.androidPhone || null => ApiAppProfile.phone,
    AppClientKind.androidHd => ApiAppProfile.hd,
  };
}
