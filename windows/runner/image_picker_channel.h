#ifndef RUNNER_IMAGE_PICKER_CHANNEL_H_
#define RUNNER_IMAGE_PICKER_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <functional>
#include <memory>

#include "image_picker.h"

class ImagePickerChannel final {
 public:
  using ViewResolver = std::function<HWND(int64_t)>;
  using DialogFactory = std::function<std::unique_ptr<image_picker::Dialog>(
      image_picker::Mode, std::string)>;
  ImagePickerChannel(
      flutter::BinaryMessenger* messenger, ViewResolver resolve_view,
      DialogFactory factory = image_picker::CreateDialogForMode);
  ~ImagePickerChannel();
  ImagePickerChannel(const ImagePickerChannel&) = delete;
  ImagePickerChannel& operator=(const ImagePickerChannel&) = delete;

 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_IMAGE_PICKER_CHANNEL_H_
