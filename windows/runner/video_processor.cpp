#include "video_processor.h"

#include <cstring>

namespace {
using Microsoft::WRL::ComPtr;
constexpr GUID kProcessorId{0xfe763db2, 0x6856, 0x4fae,
                            {0x9f, 0xc7, 0x70, 0x11, 0xea, 0xce, 0x98, 0x95}};
constexpr GUID kDeviceUsed{0xa6c4d09d, 0x392c, 0x4919,
                           {0xb6, 0x1a, 0xe7, 0xc7, 0x66, 0x49, 0x41, 0xbf}};
constexpr auto kInputSpace = DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P709;
constexpr auto kOutputSpace = DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709;
}  // namespace

HRESULT VideoProcessor::QueryInterface(REFIID iid, void** out) {
  if (!out) return E_POINTER;
  *out = nullptr;
  if (iid != __uuidof(IUnknown)) return E_NOINTERFACE;
  *out = static_cast<IUnknown*>(this);
  AddRef();
  return S_OK;
}

ULONG VideoProcessor::AddRef() { return ++refs_; }

ULONG VideoProcessor::Release() {
  const auto refs = --refs_;
  if (!refs) delete this;
  return refs;
}

bool VideoProcessor::Available() {
  // The stock SDK lacks the opt-in callback. Never guess a decoder ABI.
  const auto dll = GetModuleHandleW(L"libmpv-2.dll");
  const auto symbol =
      dll ? GetProcAddress(dll, "mpv_bilisail_set_processor_v1") : nullptr;
  if (!symbol) return false;
  void (*install)(decltype(&Render)) = nullptr;
  static_assert(sizeof(install) == sizeof(symbol));
  std::memcpy(&install, &symbol, sizeof(symbol));
  install(Render);
  return true;
}

ComPtr<VideoProcessor> VideoProcessor::Attach(IDXGISwapChain* chain) {
  // mpv normally creates a device per VO. Recreating processors with a new
  // format on one device caused DXGI_ERROR_DEVICE_HUNG in the hardware test.
  // Serialize admission on the platform thread and keep the marker for the
  // entire device lifetime, even when a previous swapchain has been released.
  ComPtr<ID3D11Device> device;
  UINT used = 1;
  UINT bytes = sizeof(used);
  if (FAILED(chain->GetDevice(IID_PPV_ARGS(&device))) ||
      device->GetPrivateData(kDeviceUsed, &bytes, &used) != DXGI_ERROR_NOT_FOUND ||
      FAILED(device->SetPrivateData(kDeviceUsed, sizeof(used), &used)))
    return nullptr;
  ComPtr<VideoProcessor> processor;
  processor.Attach(new VideoProcessor());
  if (FAILED(chain->SetPrivateDataInterface(kProcessorId, processor.Get())))
    return nullptr;
  return processor;
}

int VideoProcessor::Render(void* swapchain, void* texture, uint32_t slice,
                           int width, int height) {
  auto* chain = static_cast<IDXGISwapChain*>(swapchain);
  // GetPrivateData takes a reference, so release/transfer on the UI thread
  // cannot tear this processor down while the VO is using it.
  ComPtr<IUnknown> data;
  UINT size = sizeof(IUnknown*);
  if (FAILED(chain->GetPrivateData(kProcessorId, &size, data.GetAddressOf())) ||
      !data)
    return 0;
  auto* processor = static_cast<VideoProcessor*>(data.Get());
  const bool handled =
      texture && !processor->failed_ &&
      processor->Blit(chain, static_cast<ID3D11Texture2D*>(texture), slice,
                      width, height);
  processor->active_ = handled;
  if (handled) {
    ++processor->frames_;
  } else if (texture) {
    // Stop probing a rejected driver for this chain. Returning zero renders
    // this very frame through libplacebo, retaining the same clock and audio.
    processor->failed_ = true;
  }
  return handled;
}

bool VideoProcessor::Initialize(ID3D11Device* device, DXGI_FORMAT input,
                                DXGI_FORMAT output, UINT width, UINT height) {
  D3D11_VIDEO_PROCESSOR_CONTENT_DESC content{};
  content.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
  content.InputWidth = content.OutputWidth = width;
  content.InputHeight = content.OutputHeight = height;
  content.InputFrameRate = content.OutputFrameRate = {60, 1};
  content.Usage = D3D11_VIDEO_USAGE_PLAYBACK_NORMAL;
  ComPtr<ID3D11VideoProcessorEnumerator1> formats;
  BOOL supported = FALSE;
  if (FAILED(device->QueryInterface(IID_PPV_ARGS(&video_))) ||
      FAILED(video_->CreateVideoProcessorEnumerator(&content, &enumerator_)) ||
      FAILED(enumerator_.As(&formats)) ||
      FAILED(formats->CheckVideoProcessorFormatConversion(
          input, kInputSpace, output, kOutputSpace, &supported)) ||
      !supported ||
      FAILED(video_->CreateVideoProcessor(enumerator_.Get(), 0, &processor_)))
    return false;
  input_format_ = input;
  output_format_ = output;
  width_ = width;
  height_ = height;
  return true;
}

bool VideoProcessor::Blit(IDXGISwapChain* chain, ID3D11Texture2D* input,
                          UINT slice, int width, int height) {
  ComPtr<ID3D11Texture2D> output;
  if (width <= 0 || height <= 0 || width % 2 || height % 2 ||
      FAILED(chain->GetBuffer(0, IID_PPV_ARGS(&output))))
    return false;
  D3D11_TEXTURE2D_DESC src{}, dst{};
  input->GetDesc(&src);
  output->GetDesc(&dst);
  if ((src.Format != DXGI_FORMAT_NV12 && src.Format != DXGI_FORMAT_P010) ||
      (dst.Format != DXGI_FORMAT_B8G8R8A8_UNORM &&
       dst.Format != DXGI_FORMAT_R8G8B8A8_UNORM) ||
      src.Width < dst.Width || src.Height < dst.Height ||
      dst.Width != static_cast<UINT>(width) ||
      dst.Height != static_cast<UINT>(height) || slice >= src.ArraySize)
    return false;

  ComPtr<ID3D11Device> device, destination;
  input->GetDevice(&device);
  output->GetDevice(&destination);
  if (device.Get() != destination.Get() ||
      (!processor_ && !Initialize(device.Get(), src.Format, dst.Format,
                                  dst.Width, dst.Height)) ||
      src.Format != input_format_ || dst.Format != output_format_ ||
      dst.Width != width_ || dst.Height != height_)
    return false;

  ComPtr<ID3D11DeviceContext> context;
  device->GetImmediateContext(&context);
  ComPtr<ID3D11VideoContext1> video_context;
  D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC read{};
  read.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
  read.Texture2D.ArraySlice = slice;
  D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC write{};
  write.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;
  ComPtr<ID3D11VideoProcessorInputView> in;
  ComPtr<ID3D11VideoProcessorOutputView> out;
  if (FAILED(context.As(&video_context)) ||
      FAILED(video_->CreateVideoProcessorInputView(
          input, enumerator_.Get(), &read, &in)) ||
      FAILED(video_->CreateVideoProcessorOutputView(
          output.Get(), enumerator_.Get(), &write, &out)))
    return false;

  // Decoder surfaces can have padding below or beside the visible picture.
  const RECT visible{0, 0, width, height};
  auto* vp = processor_.Get();
  video_context->VideoProcessorSetStreamAutoProcessingMode(vp, 0, FALSE);
  video_context->VideoProcessorSetStreamFrameFormat(
      vp, 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
  video_context->VideoProcessorSetStreamColorSpace1(vp, 0, kInputSpace);
  video_context->VideoProcessorSetOutputColorSpace1(vp, kOutputSpace);
  video_context->VideoProcessorSetStreamSourceRect(vp, 0, TRUE, &visible);
  video_context->VideoProcessorSetStreamDestRect(vp, 0, TRUE, &visible);
  video_context->VideoProcessorSetOutputTargetRect(vp, TRUE, &visible);
  D3D11_VIDEO_PROCESSOR_STREAM stream{};
  stream.Enable = TRUE;
  stream.pInputSurface = in.Get();
  stream.InputFrameOrField = frames_.load();
  return SUCCEEDED(video_context->VideoProcessorBlt(
      vp, out.Get(), stream.InputFrameOrField, 1, &stream));
}
