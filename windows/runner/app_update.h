#ifndef RUNNER_APP_UPDATE_H_
#define RUNNER_APP_UPDATE_H_

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterAppUpdate(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_APP_UPDATE_H_
