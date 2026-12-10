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
    static func snapshot() -> HostLoadSnapshot {
        var loads = [Double](repeating: 0, count: 3)
        let load1m: Double
        if Darwin.getloadavg(&loads, 3) > 0 {
            load1m = loads[0]
        } else {
            load1m = 0.0
        }
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let memGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
        return HostLoadSnapshot(loadAvg1m: load1m, logicalCores: cores, physicalMemoryGB: memGB)
    }
}
