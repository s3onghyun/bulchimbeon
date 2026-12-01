import CoreGraphics
import Foundation
import ObjectiveC

/// 🥽 야투경 (실험적): macOS 비공개 기능 `CGVirtualDisplay` 로 1920×1080 가상 화면 하나를 띄운다.
///
/// 공개 API 가 없어 헤더 없이 런타임에 클래스를 찾는다 (`NSClassFromString`). 클래스나 메서드가 없으면
/// `isSupported` 가 false 라 메뉴 항목이 비활성이 되고 아무것도 부르지 않는다.
/// 객체를 놓으면 화면이 바로 사라지고, 앱이 강제 종료돼도 WindowServer 가 프로세스와 함께 거둔다
/// (실측 2026-12-01, `CGXVirtualDisplayDestroy`). 그래서 덮개 근무와 달리 감시병이 필요 없다.
@MainActor
final class VirtualDisplay {
    // DeskPad(0x3456/0x1234)와 겹치면 둘 중 하나가 화면을 못 만든다 (실측). 'BC' 'BD' + 고정 일련번호
    private static let vendorID: UInt32 = 0x4243
    private static let productID: UInt32 = 0x4244
    private static let serial: UInt32 = 0x2026_1201
    private static let width: UInt32 = 1920, height: UInt32 = 1080

    private static let descriptorSetters = ["setQueue:", "setName:", "setMaxPixelsWide:", "setMaxPixelsHigh:",
                                            "setSizeInMillimeters:", "setVendorID:", "setProductID:", "setSerialNum:",
                                            "setTerminationHandler:"]

    /// 이 macOS 에 필요한 비공개 클래스·메서드가 모두 있는가
    static var isSupported: Bool {
        guard let descriptor = NSClassFromString("CGVirtualDisplayDescriptor"),
              let settings = NSClassFromString("CGVirtualDisplaySettings"),
              let mode = NSClassFromString("CGVirtualDisplayMode"),
              let display = NSClassFromString("CGVirtualDisplay") else { return false }
        return descriptorSetters.allSatisfy { descriptor.instancesRespond(to: NSSelectorFromString($0)) }
            && ["setHiDPI:", "setModes:"].allSatisfy { settings.instancesRespond(to: NSSelectorFromString($0)) }
            && mode.instancesRespond(to: NSSelectorFromString("initWithWidth:height:refreshRate:"))
            && ["initWithDescriptor:", "applySettings:", "displayID"].allSatisfy { display.instancesRespond(to: NSSelectorFromString($0)) }
    }

    private var display: NSObject?
    private var onLost: (() -> Void)?

    var isActive: Bool { display != nil }

    /// 화면을 만든다. 실패하면 false. `onLost` 는 macOS 가 화면을 거뒀을 때 (`stop()` 으로 내린 때는 부르지 않는다).
    func start(onLost: @escaping () -> Void) -> Bool {
        guard display == nil else { return true }
        guard Self.isSupported,
              let descriptorType = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let settingsType = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
              let modeClass = NSClassFromString("CGVirtualDisplayMode"),
              let displayClass = NSClassFromString("CGVirtualDisplay") else { return false }

        let descriptor = descriptorType.init()
        descriptor.setValue(DispatchQueue.main, forKey: "queue")
        descriptor.setValue("Bulchimbeon Night Vision", forKey: "name")
        descriptor.setValue(Self.width, forKey: "maxPixelsWide")
        descriptor.setValue(Self.height, forKey: "maxPixelsHigh")
        descriptor.setValue(NSValue(size: CGSize(width: 527, height: 296)), forKey: "sizeInMillimeters") // 24인치 16:9
        descriptor.setValue(Self.vendorID, forKey: "vendorID")
        descriptor.setValue(Self.productID, forKey: "productID")
        descriptor.setValue(Self.serial, forKey: "serialNum")
        let terminated: @convention(block) (AnyObject?, AnyObject?) -> Void = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.lost() } // 위 queue = main
        }
        descriptor.setValue(unsafeBitCast(terminated, to: AnyObject.self), forKey: "terminationHandler")

        guard let mode = Self.make(modeClass, "initWithWidth:height:refreshRate:", { imp, raw, sel in
            unsafeBitCast(imp, to: InitModeIMP.self)(raw, sel, Self.width, Self.height, 60)
        }), let created = Self.make(displayClass, "initWithDescriptor:", { imp, raw, sel in
            unsafeBitCast(imp, to: InitObjectIMP.self)(raw, sel, descriptor)
        }) else { return false }

        let settings = settingsType.init()
        settings.setValue(0 as UInt32, forKey: "hiDPI")
        settings.setValue([mode], forKey: "modes")
        let applySel = NSSelectorFromString("applySettings:")
        guard let applyImp = class_getMethodImplementation(displayClass, applySel),
              unsafeBitCast(applyImp, to: ApplyIMP.self)(created, applySel, settings) != 0,
              (created.value(forKey: "displayID") as? UInt32 ?? 0) != 0 else { return false }

        display = created
        self.onLost = onLost
        return true
    }

    /// 화면을 내린다 (객체를 놓으면 macOS 가 바로 지운다).
    func stop() {
        onLost = nil
        display = nil
    }

    private func lost() {
        guard display != nil else { return }
        let handler = onLost
        stop()
        handler?()
    }

    // MARK: - 런타임 호출 (헤더가 없어 objc_msgSend 를 메서드 구현으로 직접 부른다)

    private typealias AllocIMP = @convention(c) (AnyClass, Selector) -> UnsafeMutableRawPointer?
    private typealias InitObjectIMP = @convention(c) (UnsafeMutableRawPointer, Selector, AnyObject) -> UnsafeMutableRawPointer?
    private typealias InitModeIMP = @convention(c) (UnsafeMutableRawPointer, Selector, UInt32, UInt32, Double) -> UnsafeMutableRawPointer?
    private typealias ApplyIMP = @convention(c) (AnyObject, Selector, AnyObject) -> Int8 // ObjC BOOL

    /// `[[cls alloc] <initializer>]`. alloc 의 +1 은 init 이 넘겨받고, init 이 돌려준 +1 을 여기서 가진다.
    private static func make(_ cls: AnyClass, _ initializer: String,
                             _ call: (IMP, UnsafeMutableRawPointer, Selector) -> UnsafeMutableRawPointer?) -> NSObject? {
        let allocSel = NSSelectorFromString("alloc"), initSel = NSSelectorFromString(initializer)
        guard let meta = object_getClass(cls),
              let allocImp = class_getMethodImplementation(meta, allocSel),
              let initImp = class_getMethodImplementation(cls, initSel),
              let raw = unsafeBitCast(allocImp, to: AllocIMP.self)(cls, allocSel),
              let object = call(initImp, raw, initSel) else { return nil }
        return Unmanaged<NSObject>.fromOpaque(object).takeRetainedValue()
    }
}
