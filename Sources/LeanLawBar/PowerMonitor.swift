import Darwin
import Foundation
import IOKit.ps
import LeanLawBarCore

enum PowerMonitor {
    static func isOnACPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            // Desktop Macs without batteries are always on AC power
            return true
        }
        if let type = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String? {
            return type == kIOPSACPowerValue
        }
        return true
    }
}

enum HostMonitor {
    private final class CPUBaselineState: @unchecked Sendable {
        let lock = NSLock()
        var previousTicks: (user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)?
        var recentSamples: [Double] = []
    }

    private static let cpuState = CPUBaselineState()

    static func primeBaseline() {
        _ = sampleCPUUsagePct(recordSample: false)
    }

    static func sample() -> HostLoadSnapshot {
        var loads = [Double](repeating: 0, count: 3)
        let load1m: Double = (Darwin.getloadavg(&loads, 3) > 0) ? loads[0] : 0.0
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let physBytes = ProcessInfo.processInfo.physicalMemory
        let memGB = Double(physBytes) / 1_073_741_824.0

        let cpuPct = sampleCPUUsagePct(recordSample: true)
        let memUsedPct = readMemoryUsedPct(totalPhysicalBytes: physBytes)
        let pressure = readMemoryPressureLevel()

        return HostLoadSnapshot(
            loadAvg1m: load1m,
            logicalCores: cores,
            physicalMemoryGB: memGB,
            cpuUsagePct: cpuPct,
            memoryUsedPct: memUsedPct,
            memoryPressureLevel: pressure
        )
    }

    static func snapshot() -> HostLoadSnapshot {
        sample()
    }

    private static func sampleCPUUsagePct(recordSample: Bool) -> Double {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        var info = host_cpu_load_info_data_t()
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0.0 }

        let current = (
            user: info.cpu_ticks.0,
            system: info.cpu_ticks.1,
            idle: info.cpu_ticks.2,
            nice: info.cpu_ticks.3
        )

        cpuState.lock.lock()
        defer { cpuState.lock.unlock() }

        guard let prev = cpuState.previousTicks else {
            cpuState.previousTicks = current
            return 0.0
        }

        let dUser = current.user &- prev.user
        let dSys = current.system &- prev.system
        let dIdle = current.idle &- prev.idle
        let dNice = current.nice &- prev.nice
        let total = Double(dUser) + Double(dSys) + Double(dIdle) + Double(dNice)

        // Update baseline only if meaningful ticks elapsed (>= 200ms equivalent) so rapid UI re-reads don't produce noisy 0-tick deltas
        guard total >= 20 else {
            return smoothedCPU(cpuState.recentSamples)
        }
        cpuState.previousTicks = current

        let busy = Double(dUser) + Double(dSys) + Double(dNice)
        let rawPct = min(100.0, max(0.0, (busy / total) * 100.0))
        if recordSample {
            cpuState.recentSamples.append(rawPct)
            if cpuState.recentSamples.count > 3 {
                cpuState.recentSamples.removeFirst(cpuState.recentSamples.count - 3)
            }
            return smoothedCPU(cpuState.recentSamples)
        }
        return rawPct
    }

    private static func smoothedCPU(_ samples: [Double]) -> Double {
        guard !samples.isEmpty else { return 0.0 }
        let sum = samples.reduce(0.0, +)
        return ((sum / Double(samples.count)) * 10.0).rounded() / 10.0
    }

    private static func readMemoryUsedPct(totalPhysicalBytes: UInt64) -> Double {
        guard totalPhysicalBytes > 0 else { return 0.0 }
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        var vm = vm_statistics64_data_t()
        let kr: kern_return_t = withUnsafeMutablePointer(to: &vm) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0.0 }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let appPages = max(Int64(0), Int64(vm.internal_page_count) - Int64(vm.purgeable_count))
        let usedPages = appPages + Int64(vm.wire_count) + Int64(vm.compressor_page_count)
        let usedBytes = Double(max(Int64(0), usedPages)) * Double(pageSize)
        let pct = min(100.0, max(0.0, (usedBytes / Double(totalPhysicalBytes)) * 100.0))
        return (pct * 10.0).rounded() / 10.0
    }

    private static func readMemoryPressureLevel() -> Int {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            return max(1, Int(level))
        }
        return 1
    }
}
