/// Rendering preferences for the visible surface, independent of decoding.
enum SuperResolution { off, efficiency, quality }

typedef VideoEnhancements = ({
  SuperResolution superResolution,
  bool interpolation,
});

const noVideoEnhancements = (
  superResolution: SuperResolution.off,
  interpolation: false,
);
