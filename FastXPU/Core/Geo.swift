import Foundation
import CoreLocation

struct Fix {
    let latitude: Double
    let longitude: Double
    let country: String
    let province: String
    let city: String
    let district: String
    let township: String
    let street: String
    let address: String
}

/// 定位。签到 / 销假都要先判断是否在围栏内，所以这里只要一次「够准」的定位：
/// 优先用 60 秒内的缓存，否则实时取一次，15 秒拿不到就抛错。
final class GeoFetcher: NSObject, CLLocationManagerDelegate {

    static let shared = GeoFetcher()
    private let mgr = CLLocationManager()
    private var cont: CheckedContinuation<CLLocation, Error>?
    private var authCont: CheckedContinuation<Void, Never>?
    private let lock = NSLock()

    private override init() {
        super.init()
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyBest
    }

    func hasPermission() -> Bool {
        let s = mgr.authorizationStatus
        return s == .authorizedWhenInUse || s == .authorizedAlways
    }

    func requestPermission() async {
        if mgr.authorizationStatus != .notDetermined { return }
        await withCheckedContinuation { c in
            lock.lock()
            authCont = c
            lock.unlock()
            mgr.requestWhenInUseAuthorization()
        }
    }

    func location() async throws -> CLLocation {
        if !hasPermission() {
            await requestPermission()
        }
        guard hasPermission() else { throw XpuError("没有定位权限，去系统设置里给一下") }

        // 60 秒内的缓存够用（围栏判断不需要厘米级）
        if let cached = mgr.location, Date().timeIntervalSince(cached.timestamp) < 60 {
            return cached
        }

        let fresh: CLLocation? = try await withCheckedThrowingContinuation { c in
            lock.lock()
            cont = c
            lock.unlock()
            mgr.requestLocation()
        }
        guard let loc = fresh ?? mgr.location else { throw XpuError("定位超时，检查一下定位开关") }
        return loc
    }

    func locationDidChange(_ locations: [CLLocation]) {
        guard let l = locations.last else { return }
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(returning: l)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        locationDidChange(locations)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(throwing: error)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        lock.lock()
        let c = authCont
        authCont = nil
        lock.unlock()
        c?.resume()
    }
}

enum Geo {

    /// 两次定位之间隔得够近就算准
    static func distanceMeters(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
        let r = 6371000.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLng = (lng2 - lng1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLng / 2) * sin(dLng / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }

    /// 取一次定位并反地理编码。反地理编码失败时地址字段留空，不影响签到本身。
    static func fix() async throws -> Fix {
        let loc = try await GeoFetcher.shared.location()
        var country = "", province = "", city = "", district = "", township = "", street = "", address = ""
        if let pm = try? await CLGeocoder().reverseGeocodeLocation(loc).first {
            country = pm.country ?? ""
            province = pm.administrativeArea ?? ""
            city = pm.locality ?? pm.subAdministrativeArea ?? ""
            district = pm.subLocality ?? ""
            township = pm.subThoroughfare ?? ""
            street = pm.thoroughfare ?? ""
            address = [province, city, district, township, street]
                .filter { !$0.isEmpty }.joined()
            if let name = pm.name, !name.isEmpty, !address.contains(name) {
                address = address + name
            }
        }
        return Fix(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude,
                   country: country, province: province, city: city, district: district,
                   township: township, street: street, address: address)
    }
}
