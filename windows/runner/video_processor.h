#ifndef RUNNER_VIDEO_PROCESSOR_H_
#define RUNNER_VIDEO_PROCESSOR_H_

#include <d3d11_4.h>
#include <dxgi1_6.h>
#include <wrl/client.h>

#include <atomic>

// One processor per DXGI chain. mpv owns all video timing and Present calls.
// The native hook borrows the decoded texture on the same VO thread.
class VideoProcessor final : public IUnknown {
 public:
  static bool Available();
  static Microsoft::WRL::ComPtr<VideoProcessor> Attach(IDXGISwapChain* chain);
  static int Render(void* swapchain, void* texture, uint32_t slice, int width,
                    int height);
  bool active() const { return active_.load(); }
  UINT frames() const { return frames_.load(); }
  DXGI_FORMAT input_format() const { return input_format_.load(); }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override;
  ULONG STDMETHODCALLTYPE AddRef() override;
  ULONG STDMETHODCALLTYPE Release() override;

 private:
  bool Initialize(ID3D11Device* device, DXGI_FORMAT input, DXGI_FORMAT output,
                  UINT width, UINT height);
  bool Blit(IDXGISwapChain* chain, ID3D11Texture2D* input, UINT slice,
            int width, int height);

  std::atomic<ULONG> refs_{1};
  std::atomic<bool> active_{false};
  std::atomic<UINT> frames_{0};
  std::atomic<DXGI_FORMAT> input_format_{DXGI_FORMAT_UNKNOWN};

  // Only the VO thread touches these. No references to buffers or swapchains
  // may escape a callback, even while a view is being detached.
  bool failed_ = false;
  UINT width_ = 0;
  UINT height_ = 0;
  DXGI_FORMAT output_format_ = DXGI_FORMAT_UNKNOWN;
  Microsoft::WRL::ComPtr<ID3D11VideoDevice> video_;
  Microsoft::WRL::ComPtr<ID3D11VideoProcessorEnumerator> enumerator_;
  Microsoft::WRL::ComPtr<ID3D11VideoProcessor> processor_;
};

#endif  // RUNNER_VIDEO_PROCESSOR_H_
