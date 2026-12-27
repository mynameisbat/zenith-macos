import Foundation

extension DisplayBrightnessService {
    // MARK: Probing

    func installNativeWriter(_ runtime: Runtime) {
        let native = native
        let id = runtime.id
        runtime.brightnessWriter = CoalescedWriter(queue: runtime.queue, minInterval: 0) { value in
            native.setBrightness(value, of: id)
        }
    }

    private func installGammaWriter(_ runtime: Runtime) {
        let dimmer = dimmer
        let id = runtime.id
        runtime.brightnessWriter = CoalescedWriter(queue: runtime.queue, minInterval: 0) { value in
            dimmer.setBrightness(value, for: id)
        }
    }

    private func installDDCWriters(_ runtime: Runtime, device: DDCDevice) {
        let brightnessMaximum = Double(runtime.ddcBrightnessMaximum)
        let volumeMaximum = Double(runtime.ddcVolumeMaximum)
        runtime.brightnessWriter = CoalescedWriter(queue: runtime.queue, minInterval: writeInterval) { value in
            device.write(VCPCode.brightness, value: UInt16((value * brightnessMaximum).rounded()))
        }
        runtime.volumeWriter = CoalescedWriter(queue: runtime.queue, minInterval: writeInterval) { value in
            device.write(VCPCode.volume, value: UInt16((value * volumeMaximum).rounded()))
        }
    }

    func readNative(_ id: UInt32, generation current: Int) {
        guard let runtime = runtimes[id] else { return }
        let native = native
        let epoch = runtime.epoch
        begin()
        runtime.queue.async { [weak self] in
            let value = native.brightness(of: id)
            Task { @MainActor in
                self?.finishNativeRead(id: id, epoch: epoch, generation: current, value: value)
                self?.end()
            }
        }
    }

    private func finishNativeRead(id: UInt32, epoch: Int, generation current: Int, value: Double?) {
        guard current == generation, let runtime = runtimes[id] else { return }
        guard let value else {
            settleWithoutDDC(id)
            return
        }
        let keepsUserValue = runtime.epoch != epoch
        update(id) {
            $0.isProbing = false
            if !keepsUserValue { $0.brightness = value }
        }
    }

    func probeDDC(_ descriptors: [DisplayDescriptor], generation current: Int) {
        let inventory = inventory
        begin()
        inventoryQueue.async { [weak self] in
            let links = inventory.ddcLinks(for: descriptors)
            Task { @MainActor in
                self?.startDDCReads(descriptors: descriptors, links: links, generation: current)
                self?.end()
            }
        }
    }

    private struct DDCProbe: Sendable {
        let device: DDCDevice
        let brightness: DDCReadResult
        let volume: DDCReadResult
        let input: UInt8?
    }

    private func startDDCReads(descriptors: [DisplayDescriptor], links: [UInt32: DDCLink], generation current: Int) {
        guard current == generation else { return }
        for descriptor in descriptors {
            guard let runtime = runtimes[descriptor.id], let link = links[descriptor.id] else {
                settleWithoutDDC(descriptor.id)
                continue
            }
            let chip = chipMemory[descriptor.key] ?? link.initialChip
            let device = DDCDevice(transport: link.transport, initialChip: chip, timing: timing)
            let epoch = runtime.epoch
            begin()
            runtime.queue.async { [weak self] in
                let brightness = device.read(VCPCode.brightness)
                // Volume only from a display that answers brightness: the chip is settled by then.
                let volume = brightness.fraction == nil ? DDCReadResult.failed : device.read(VCPCode.volume)
                let input = brightness.fraction == nil ? nil : Self.inputSource(from: device.read(VCPCode.inputSource))
                let probe = DDCProbe(device: device, brightness: brightness, volume: volume, input: input)
                Task { @MainActor in
                    self?.finishDDCProbe(descriptor: descriptor, epoch: epoch, generation: current, probe: probe)
                    self?.end()
                }
            }
        }
    }

    private func finishDDCProbe(descriptor: DisplayDescriptor, epoch: Int, generation current: Int, probe: DDCProbe) {
        guard current == generation, let runtime = runtimes[descriptor.id] else { return }
        guard case let .value(_, maximum) = probe.brightness, let fraction = probe.brightness.fraction, maximum > 0 else {
            settleWithoutDDC(descriptor.id)
            return
        }
        if probe.device.isChipConfirmed { chipMemory[descriptor.key] = probe.device.chip }
        runtime.ddc = probe.device
        runtime.ddcBrightnessMaximum = maximum
        if case let .value(_, volumeMaximum) = probe.volume, volumeMaximum > 0 { runtime.ddcVolumeMaximum = volumeMaximum }
        installDDCWriters(runtime, device: probe.device)
        let keepsUserValue = runtime.epoch != epoch
        update(descriptor.id) {
            $0.backend = .ddc
            $0.isProbing = false
            if !keepsUserValue { $0.brightness = fraction }
            $0.volume = probe.volume.fraction
            $0.inputSource = probe.input
            $0.inputSources = nil
        }
        if probe.input != nil { loadInputList(descriptor: descriptor, device: probe.device, generation: current) }
    }

    /// Reads which inputs the monitor lists (its capabilities string, about a second), after the values the page
    /// shows first, on the display's own queue. Remembered per display for the rest of the launch.
    private func loadInputList(descriptor: DisplayDescriptor, device: DDCDevice, generation current: Int) {
        if let known = inputListMemory[descriptor.key] {
            update(descriptor.id) { $0.inputSources = known.isEmpty ? nil : known }
            return
        }
        guard let runtime = runtimes[descriptor.id] else { return }
        begin()
        runtime.queue.async { [weak self] in
            let listed = device.readCapabilities().flatMap(DisplayInputSource.parseCapabilities)
            Task { @MainActor in
                self?.finishInputList(descriptor: descriptor, generation: current, listed: listed)
                self?.end()
            }
        }
    }

    private func finishInputList(descriptor: DisplayDescriptor, generation current: Int, listed: [UInt8]?) {
        inputListMemory[descriptor.key] = listed ?? []
        guard current == generation else { return }
        update(descriptor.id) { $0.inputSources = listed }
    }

    func applyReload(id: UInt32, epoch: Int, generation current: Int, brightness: Double?, volume: Double?, input: UInt8?) {
        guard current == generation, let runtime = runtimes[id], runtime.epoch == epoch else { return }
        update(id) {
            if let brightness { $0.brightness = brightness }
            if let volume, $0.volume != nil { $0.volume = volume }
            if let input, $0.inputSource != nil { $0.inputSource = input }
        }
    }

    /// The display has no usable DisplayServices or DDC control: dim it in software if it has a gamma table.
    func settleWithoutDDC(_ id: UInt32) {
        guard let runtime = runtimes[id] else { return }
        runtime.resetControl()
        let backend = DisplayBackendPolicy.choose(nativeCanChange: false, ddcBrightnessReadable: false, gammaAvailable: dimmer.isAvailable(for: id))
        if backend == .gamma {
            installGammaWriter(runtime)
            if !dimmer.dimmedDisplays.contains(id), let saved = preferences.gammaBrightness(forDisplayKey: runtime.key) {
                // Dimmed when Zenith last ran, or before this monitor was unplugged.
                dimmer.setBrightness(saved, for: id)
            } else {
                dimmer.reapply(id)
            }
        }
        let value = backend == .gamma ? dimmer.value(for: id) : 1
        update(id) {
            $0.backend = backend
            $0.isProbing = false
            $0.volume = nil
            $0.inputSource = nil
            $0.inputSources = nil
            $0.brightness = value
        }
    }
}
