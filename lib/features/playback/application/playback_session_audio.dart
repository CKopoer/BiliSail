part of 'playback_session.dart';

extension _SessionAudio on PlaybackSession {
  void _onAudioFocus(PlaybackAudioEvent event) {
    if (_closing || _disposed || !sourceMatchesAccount) return;
    switch (event) {
      case PlaybackAudioEvent.interrupt:
        if (!_playbackAllowed || !_desiredPlaying) return;
        _setDucked(false);
        ++_audioIntentRevision;
        _interruptedGeneration = _generation;
        unawaited(_pause());
      case PlaybackAudioEvent.stop:
        unawaited(pause());
      case PlaybackAudioEvent.endWithoutResume:
        if (_interruptedGeneration == _generation) {
          unawaited(_releaseAudioFocus());
        }
      case PlaybackAudioEvent.resume:
        final interrupted = _interruptedGeneration;
        if (interrupted == _generation &&
            _playbackAllowed &&
            !sleepTimer.elapsed) {
          unawaited(_play(manual: false));
        }
      case PlaybackAudioEvent.duck:
      case PlaybackAudioEvent.unduck:
        _setDucked(event == PlaybackAudioEvent.duck);
    }
  }

  void _setDucked(bool ducked) {
    if (_ducked == ducked) return;
    _ducked = ducked;
    unawaited(_applyAudioGain());
  }

  Future<void> _releaseAudioFocus() async {
    _interruptedGeneration = null;
    _setDucked(false);
    await audioFocus?.release(_focusListener);
  }

  bool _canStartAudio(int generation, int revision) =>
      !_disposed &&
      !_closing &&
      revision == _audioIntentRevision &&
      generation == _generation &&
      _desiredPlaying &&
      _playbackAllowed &&
      !sleepTimer.elapsed &&
      !isCastingRemotely &&
      sourceMatchesAccount;

  Future<void> _changeMixing(bool enabled) async {
    final generation = _generation;
    final revision = _audioIntentRevision;
    if (_interruptedGeneration != null) await _releaseAudioFocus();
    if (_disposed || _closing || enabled != _settings.allowAudioMixing) return;
    await audioFocus!.configure(enabled);
    if (!_canStartAudio(generation, revision) ||
        enabled != _settings.allowAudioMixing ||
        temporarilyMuted ||
        _tabMuted ||
        commandVolume == 0 ||
        (media == null && _openingLiveGeneration != generation)) {
      return;
    }
    final access = await audioFocus!.acquire(_focusListener);
    if (!_canStartAudio(generation, revision)) return;
    if (access != PlaybackAudioAccess.granted) {
      _audioUnavailable = true;
      await pause();
    }
  }

  Future<bool> _requestAudioFocus(
    int generation, {
    bool opening = false,
  }) async {
    final revision = _audioIntentRevision;
    final manual = _manualAudioRevision == revision;
    _manualAudioRevision = null;
    if (!_canStartAudio(generation, revision)) return false;
    final volume = opening || _resolving ? _openingVolume : commandVolume;
    if (temporarilyMuted || _tabMuted || volume == 0) {
      await _releaseAudioFocus();
      return _canStartAudio(generation, revision);
    }
    final access = await audioFocus!.acquire(_focusListener);
    if (!_canStartAudio(generation, revision)) return false;
    if (access == PlaybackAudioAccess.granted) {
      if (_audioUnavailable) {
        _audioUnavailable = false;
        _notify();
      }
      return true;
    }
    if (access == PlaybackAudioAccess.stale) return false;
    _audioUnavailable = true;
    if (manual &&
        !_audioOnly &&
        (access == PlaybackAudioAccess.denied ||
            access == PlaybackAudioAccess.interrupted)) {
      // Keep the user's volume in snapshots and checkpoints. No audible frame
      // may be submitted before the native mute has completed.
      _suppressedVolume = volume;
      if (!opening) {
        try {
          await engine.setVolume(0);
        } on PlayerFailure {
          if (generation == _generation) {
            _suppressedVolume = null;
            _desiredPlaying = false;
            await _releaseAudioFocus();
          }
          rethrow;
        }
        if (!_canStartAudio(generation, revision)) return false;
      }
    } else {
      _markLivePaused();
      _desiredPlaying = false;
    }
    await _releaseAudioFocus();
    _notify();
    return _canStartAudio(generation, revision) && temporarilyMuted;
  }
}
