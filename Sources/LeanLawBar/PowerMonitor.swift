import Foundation
import IOKit.ps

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
