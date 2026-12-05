import os

/// 상태 변화 기록. 점검할 때 보기:
/// /usr/bin/log stream --predicate 'subsystem == "io.github.kyoe-23.snowkyo"' --level info
enum Log {
    static let state = Logger(subsystem: "io.github.kyoe-23.snowkyo", category: "state")
}
