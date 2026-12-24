extension Player {
    public var canLoopBestPart: Bool {
        phase == .ready && !stopsAtEndOfSong && duration.isFinite && duration >= 2.3 && current != nil
    }

    @discardableResult
    public func startBestPartLoop() -> Bool {
        guard canLoopBestPart, duration >= 4.3, let entry = queue.current,
              let item = avPlayer.currentItem, occurrences[ObjectIdentifier(item)] == entry.id else { return false }
        resetBestPart(rearm: true)
        let request = UUID()
        loopRequest = request
        loopItem = ObjectIdentifier(item)
        findingBestPart = true
        let length = duration
        let analyzer = autoMixAnalyzer()
        let existing = currentStream
        loopTask = Task { @MainActor [weak self] in
            let stream: ResolvedStream?
            if let existing, existing.videoId == entry.song.id, existing.isFresh(at: Date()) {
                stream = existing
            } else {
                stream = try? await self?.audio(for: entry.song)
            }
            var result: BestPart?
            if let stream, !Task.isCancelled {
                result = await analyzer.bestPart(for: stream, duration: length)
            }
            guard let self, !Task.isCancelled, self.loopRequest == request else { return }
            self.findingBestPart = false
            self.loopTask = nil
            guard let result, self.queue.current?.id == entry.id,
                  self.avPlayer.currentItem.map(ObjectIdentifier.init) == self.loopItem,
                  self.activateBestPart(result) else {
                self.resetBestPart(rearm: true)
                self.bestPartUnavailable = true
                return
            }
        }
        return true
    }

    @discardableResult
    public func loopFromHere(length: Double = 16) -> Bool {
        guard canLoopBestPart, let part = BestPart.manual(at: position(), duration: duration, length: length)
        else { return false }
        resetBestPart(rearm: false)
        return activateBestPart(part)
    }

    public func stopBestPartLoop() {
        resetBestPart(rearm: true)
    }

    private func activateBestPart(_ part: BestPart) -> Bool {
        guard canLoopBestPart, let item = avPlayer.currentItem, let id = occurrences[ObjectIdentifier(item)],
              id == queue.current?.id, part.start >= 0, part.end <= duration, part.end > part.start else { return false }
        endTransition()
        finishTail()
        cancelFadeIn()
        disarmCrossfade()
        loopItem = ObjectIdentifier(item)
        loopOriginalEnd = item.forwardPlaybackEndTime
        avPlayer.actionAtItemEnd = .pause
        mixerRepeats = 0
        bestPart = part
        seekBestPart(to: part.start)
        return true
    }

    // Keep the queue and app duration intact. Only the current item's media stop changes.
    private func seekBestPart(to time: Double) {
        guard let part = bestPart, let item = avPlayer.currentItem,
              ObjectIdentifier(item) == loopItem else { return }
        let ticket = UUID()
        loopSeek = ticket
        timeAnchor = TimeAnchor(position: time, date: Date(), rate: 0)
        let target = CMTime(seconds: time, preferredTimescale: 48_000)
        avPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.loopSeek == ticket, let active = self.avPlayer.currentItem,
                      ObjectIdentifier(active) == self.loopItem, self.bestPart == part else { return }
                self.loopSeek = nil
                guard finished else {
                    self.stopBestPartLoop()
                    self.bestPartUnavailable = true
                    return
                }
                active.forwardPlaybackEndTime = CMTime(seconds: part.end, preferredTimescale: 48_000)
                if self.wantsToPlay && !self.resumeAfterInterruption && self.avPlayer.rate == 0 {
                    self.restoreStallWaiting()
                    self.heardRate = 1
                    self.avPlayer.play()
                }
                self.sampleTime()
                self.updateNowPlaying()
            }
        }
    }

    private func restartBestPart(_ item: ObjectIdentifier) -> Bool {
        guard let part = bestPart, loopItem == item,
              avPlayer.currentItem.map(ObjectIdentifier.init) == item else { return false }
        if loopSeek == nil {
            let limit = UserDefaults.standard.integer(forKey: "mx.repeat")
            if limit > 0 && mixerRepeats >= limit {
                resetBestPart(rearm: true)
                if part.end >= duration - 0.1 { return false }
                seek(to: part.end)
                if wantsToPlay { resume() }
                return true
            }
            mixerRepeats += 1
            seekBestPart(to: part.start)
        }
        return true
    }

    private func resetBestPart(rearm: Bool) {
        bestPartUnavailable = false
        guard loopItem != nil || findingBestPart || bestPart != nil else { return }
        loopRequest = nil
        loopTask?.cancel()
        loopTask = nil
        findingBestPart = false
        loopSeek = nil
        let active = bestPart != nil
        if active, let item = avPlayer.currentItem, ObjectIdentifier(item) == loopItem {
            item.forwardPlaybackEndTime = loopOriginalEnd
        }
        loopOriginalEnd = .invalid
        loopItem = nil
        bestPart = nil
        if active {
            avPlayer.actionAtItemEnd = stopsAtEndOfSong ? .pause : .advance
            if rearm { armCrossfade() }
        }
    }
}

extension Player {
    public func mixerWave() async -> [Float] {
        guard let id = current?.id else { return [] }
        let file = currentStream.flatMap { $0.videoId == id && $0.url.isFileURL ? $0.url : nil }
        return await autoMixAnalyzer().waveform(id: id, local: file, duration: duration)
    }

    public func saveMixerProfile(_ id: String) {
        let d = UserDefaults.standard
        let gains = d.array(forKey: "mixer.eq.gains") as? [Double] ?? Array(repeating: 0, count: 10)
        guard [10,31].contains(gains.count) else { return }
        d.set(gains, forKey: "mx.eq." + id)
        refreshMixerProfile()
    }

    public func refreshMixerProfile() {
        let d = UserDefaults.standard
        let global = d.array(forKey: "mixer.eq.gains") as? [Double] ?? equalizer.gains.map(Double.init)
        let personal = current.flatMap { d.array(forKey: "mx.eq." + $0.id) as? [Double] }
        let gains = personal ?? global
        TransitionDSP.setEqualizer(gains.map(Float.init))
        updateMixerEffects()
    }

    private func updateMixerEffects() {
        let d = UserDefaults.standard
        let f = SIMD4<Float>(d.float(forKey:"mx.bass"), d.float(forKey:"mx.vocal"),
                             d.float(forKey:"mx.stereo"), d.bool(forKey:"mx.night") ? 1 : 0)
        TransitionDSP.setMixerEffects(f)
    }
}

extension Player {
    public func loopChorus(start: Double, end: Double) -> Bool {
        guard canLoopBestPart, start.isFinite, end.isFinite, start >= 0, end <= duration, end - start >= 2 else { return false }
        resetBestPart(rearm: false)
        return activateBestPart(BestPart(start: start, end: end))
    }
}
