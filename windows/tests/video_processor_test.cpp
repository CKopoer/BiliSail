#include "../runner/video_processor.h"

#include <cassert>
#include <iostream>
#include <vector>

namespace {
using Microsoft::WRL::ComPtr;
constexpr UINT kWidth = 1920;
constexpr UINT kHeight = 1080;
constexpr UINT kAligned = 1088;

void Require(HRESULT hr) {
  if (FAILED(hr)) {
    std::cerr << "D3D11 call failed: " << std::hex << hr << std::endl;
    std::exit(1);
  }
}

template <typename T>
void Exercise(ID3D11Device* device, ID3D11DeviceContext* context,
              IDXGIFactory2* factory, DXGI_FORMAT format) {
  DXGI_SWAP_CHAIN_DESC1 swap{};
  swap.Width = kWidth;
  swap.Height = kHeight;
  swap.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  swap.SampleDesc.Count = 1;
  swap.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
  swap.BufferCount = 2;
  swap.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
  swap.AlphaMode = DXGI_ALPHA_MODE_IGNORE;
  ComPtr<IDXGISwapChain1> chain;
  Require(factory->CreateSwapChainForComposition(device, &swap, nullptr, &chain));

  // An invalid first slice and dark padded rows expose accidental sampling.
  // P010 is left-aligned, so an 8-bit reference code is shifted by 8.
  std::vector<T> pixels(kWidth * kAligned * 3 / 2);
  constexpr T unit = sizeof(T) == 1 ? 1 : 256;
  for (UINT y = 0; y < kHeight; ++y) {
    for (UINT x = 0; x < kWidth; ++x) {
      // Black, red and white in limited-range BT.709.
      const bool red = x >= 640 && x < 1280;
      pixels[y * kWidth + x] = (red ? 63 : x < 640 ? 16 : 235) * unit;
      pixels[(kAligned + y / 2) * kWidth + x] =
          (red ? (x % 2 == 0 ? 102 : 240) : 128) * unit;
    }
  }
  const std::vector<T> empty(pixels.size());
  constexpr UINT pitch = kWidth * sizeof(T);
  D3D11_SUBRESOURCE_DATA initial[] = {{empty.data(), pitch, 0},
                                      {pixels.data(), pitch, 0}};
  D3D11_TEXTURE2D_DESC desc{};
  desc.Width = kWidth;
  desc.Height = kAligned;
  desc.ArraySize = 2;
  desc.MipLevels = 1;
  desc.SampleDesc.Count = 1;
  desc.Format = format;
  desc.BindFlags = D3D11_BIND_DECODER;
  ComPtr<ID3D11Texture2D> input;
  Require(device->CreateTexture2D(&desc, initial, &input));
  auto render = [&](UINT slice) {
    return VideoProcessor::Render(chain.Get(), input.Get(), slice, kWidth, kHeight);
  };
  assert(!render(1));
  auto processor = VideoProcessor::Attach(chain.Get());
  assert(processor && render(1));
  assert(processor->active() && processor->frames() == 1);
  assert(processor->input_format() == format);
  ComPtr<ID3D11Texture2D> screen, readback;
  Require(chain->GetBuffer(0, IID_PPV_ARGS(&screen)));
  screen->GetDesc(&desc);
  desc.BindFlags = desc.MiscFlags = 0;
  desc.Usage = D3D11_USAGE_STAGING;
  desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
  Require(device->CreateTexture2D(&desc, nullptr, &readback));
  context->CopyResource(readback.Get(), screen.Get());
  D3D11_MAPPED_SUBRESOURCE data{};
  Require(context->Map(readback.Get(), 0, D3D11_MAP_READ, 0, &data));
  for (UINT row : {0u, kHeight / 2, kHeight - 1}) {
    auto* line = static_cast<const BYTE*>(data.pData) + row * data.RowPitch;
    for (int c = 0; c < 3; ++c) {
      assert(line[c] < 8);
      const auto red = line[960 * 4 + c];
      assert(c == 2 ? red > 247 : red < 8);
      assert(line[(kWidth - 1) * 4 + c] > 247);
    }
  }
  context->Unmap(readback.Get(), 0);
  assert(!render(2) && !processor->active());
  assert(!render(1) && processor->frames() == 1);
  assert(!VideoProcessor::Attach(chain.Get()));
}
}  // namespace

template <typename T>
void CheckFormat(DXGI_FORMAT format) {
  ComPtr<ID3D11Device> device;
  ComPtr<ID3D11DeviceContext> context;
  Require(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                            D3D11_CREATE_DEVICE_VIDEO_SUPPORT, nullptr, 0,
                            D3D11_SDK_VERSION, &device, nullptr, &context));
  ComPtr<IDXGIFactory2> factory;
  Require(CreateDXGIFactory1(IID_PPV_ARGS(&factory)));
  Exercise<T>(device.Get(), context.Get(), factory.Get(), format);
  context->ClearState();
  context->Flush();
  Require(device->GetDeviceRemovedReason());
}

int main() {
  CheckFormat<uint8_t>(DXGI_FORMAT_NV12);
  CheckFormat<uint16_t>(DXGI_FORMAT_P010);
  std::cout << "NV12 and P010 conversion, padding, slice and fallback passed\n";
}
