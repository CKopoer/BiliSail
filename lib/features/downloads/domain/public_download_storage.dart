import '../../../domain/request_cancellation.dart';
import 'download_models.dart';

final class DownloadFolder {
  const DownloadFolder({required this.path, required this.name});
  final String path;
  final String name;
}

final class DownloadFolderListing {
  DownloadFolderListing({
    this.directory,
    this.parent,
    required List<DownloadFolder> folders,
    this.truncated = false,
  }) : folders = List.unmodifiable(folders);
  final DownloadFolder? directory;
  final String? parent;
  final List<DownloadFolder> folders;
  final bool truncated;
}

/// Separate capability so existing storage providers can continue returning
/// their complete directory lists without fabricating a continuation token.
abstract interface class PagedDownloadDirectories
    implements PublicDownloadStorage {
  Future<DownloadFolderListing> listDirectoryPage(
    String? directory, {
    required int offset,
    required int limit,
  });
}

/// The Android browser owns the selection and requires it before enqueue.
abstract interface class PublicDownloadStorage implements DownloadPublisher {
  Future<bool> hasDestination();
  Future<bool> requestDirectoryAccess();
  Future<DownloadFolderListing> listDirectories(String? directory);
  Future<void> chooseDestination(String directory);
  Future<String> destination();
}

/// A system picker grants access to an optional destination in download settings.
abstract interface class PickedDownloadStorage implements DownloadPublisher {
  Future<void> rememberDirectory(String directory);
  Future<void> checkDirectory(String directory);
}

/// Publish only finished media. Staging and metadata stay in the app container.
abstract interface class DownloadPublisher {
  Future<Map<String, String>> publish(
    DownloadTask task,
    Map<String, String> files,
    RequestCancellation cancellation,
  );
  Future<void> verify(DownloadTask task);
  Future<void> delete(DownloadTask task);
}
