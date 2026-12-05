import CoreGraphics
import Foundation

/// 화면마다 지금 보이는 공간이 전체 화면 앱의 공간인지 알려 준다.
///
/// 노치가 있는 화면에서는 전체 화면 창이 노치 아래만 덮어서, 메뉴 막대 아래를 꽉 채운 최대화 창과
/// 위치·크기가 똑같다. 그래서 창 목록만으로는 둘을 가릴 수 없다.
/// 공개 API에는 공간 종류를 알려 주는 것이 없어 WindowServer의 비공개 함수를 쓴다(권한은 필요 없다).
/// 함수가 없어진 macOS에서는 nil을 돌려주고, 부르는 쪽은 창 크기로만 판정한다.
enum SpaceInfo {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    /// 공간 종류: 0 일반 데스크탑, 4 전체 화면 앱
    private static let fullScreenSpaceType = 4

    private static let functions: (MainConnection, CopyManagedDisplaySpaces)? = {
        let handle = dlopen(nil, RTLD_NOW)
        guard let conn = dlsym(handle, "CGSMainConnectionID"),
              let copy = dlsym(handle, "CGSCopyManagedDisplaySpaces") else {
            Log.state.error("공간 종류를 읽는 함수가 없어 전체 화면을 창 크기로만 판정한다")
            return nil
        }
        return (unsafeBitCast(conn, to: MainConnection.self),
                unsafeBitCast(copy, to: CopyManagedDisplaySpaces.self))
    }()

    /// keys(화면 UUID) 가운데 지금 전체 화면 공간을 보여 주는 화면. 읽지 못하면 nil.
    static func fullScreenKeys(among keys: [String]) -> Set<String>? {
        guard let (mainConnection, copySpaces) = functions,
              let list = copySpaces(mainConnection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        var result = Set<String>()
        for display in list {
            guard let current = display["Current Space"] as? [String: Any],
                  current["type"] as? Int == fullScreenSpaceType else { continue }
            let id = (display["Display Identifier"] as? String ?? "").uppercased()
            let matched = keys.filter { $0.uppercased() == id }
            // '디스플레이마다 별도의 공간'을 끄면 모든 화면이 공간 하나("Main")를 같이 쓴다.
            // 이때 전체 화면 앱이 뜨면 나머지 화면은 비워지므로 모든 화면을 전체 화면으로 본다.
            result.formUnion(matched.isEmpty ? keys : matched)
        }
        return result
    }
}
