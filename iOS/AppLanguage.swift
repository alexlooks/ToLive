import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"

    static var current: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "") ?? .simplifiedChinese
    }

    var id: String { rawValue }

    var name: String {
        switch self {
        case .simplifiedChinese: return "简体中文"
        case .english: return "English"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    func t(_ key: String) -> String {
        let zh = [
            "convert": "转换", "discover": "发现", "me": "我的", "free": "免费版",
            "select_video": "选择视频", "local_only": "视频只在此设备上处理", "original": "原片",
            "reselect": "重选", "preview": "Live Photo 预览", "loop": "循环预览",
            "clip": "剪辑片段", "timeline_help": "左右滑动浏览长视频。拖动中间移动片段，拖动两端调整时长（1–4 秒）。起始：",
            "wallpaper_speed": "动态壁纸播放倍率", "wallpaper_speed_detail": "固定输出 2 秒 · 60fps", "wallpaper_speed_hint": "1×最多保留 2 秒内容；1.5×为 3 秒；2×为 4 秒。",
            "save": "存储为 Live Photo", "save_live_photo": "存储为 Live Photo", "export_wallpaper": "导出动态壁纸", "wallpaper_hint": "动态壁纸固定输出 2 秒、60fps，以保证锁屏兼容性。", "creating": "正在生成 Live Photo…", "saving": "正在存入照片…", "reading": "正在读取视频…",
            "local_processing": "本地处理 · 不上传视频", "saved": "已存入“照片”", "discover_title": "发现功能即将开放", "discover_detail": "更多 Live Photo 灵感与工具正在准备中。",
            "account": "账号信息", "account_detail": "当前无需登录，本地即可使用", "version": "版本信息", "settings": "设置", "language": "语言", "about": "关于 ToLive",
            "membership": "当前为免费版", "privacy": "隐私", "privacy_detail": "视频仅在设备本地处理", "privacy_policy_body": "ToLive 不会将你选择的视频上传至服务器。视频转换、封面生成与 Live Photo 存储均在设备本地完成。应用仅保存你在“设置”中选择的语言偏好，不会收集、共享或出售个人数据。你可以随时在系统设置中撤销照片访问权限。", "status": "本地模式", "appearance": "外观", "system": "跟随系统", "light": "浅色", "dark": "深色",
            "error_no_video": "所选内容不包含可用的视频。", "error_export": "无法转换该视频。", "error_cover": "无法生成封面图片。", "error_permission": "请允许 ToLive 添加到“照片”。", "error_import": "无法写入“照片”图库。"
        ]
        let en = [
            "convert": "Convert", "discover": "Discover", "me": "Me", "free": "Free",
            "select_video": "Choose Video", "local_only": "Your video stays on this device", "original": "Original",
            "reselect": "Change", "preview": "Live Photo Preview", "loop": "Looping",
            "clip": "Clip", "timeline_help": "Swipe to browse. Drag the middle to move, or either end to trim (1–4 sec). Start: ",
            "wallpaper_speed": "Wallpaper playback speed", "wallpaper_speed_detail": "Fixed 2 sec · 60 fps", "wallpaper_speed_hint": "1× keeps up to 2 sec; 1.5× fits 3 sec; 2× fits 4 sec.",
            "save": "Save as Live Photo", "save_live_photo": "Save as Live Photo", "export_wallpaper": "Export Live Wallpaper", "wallpaper_hint": "Live Wallpaper is fixed at 2 seconds and 60 fps for lock-screen compatibility.", "creating": "Creating Live Photo…", "saving": "Saving to Photos…", "reading": "Reading video…",
            "local_processing": "Processed locally · Never uploaded", "saved": "Saved to Photos", "discover_title": "Discover is coming soon", "discover_detail": "More Live Photo inspiration and tools are on the way.",
            "account": "Account", "account_detail": "No sign-in needed. Use ToLive locally.", "version": "Version", "settings": "Settings", "language": "Language", "about": "About ToLive",
            "membership": "You’re on the Free plan", "privacy": "Privacy", "privacy_detail": "Videos are processed only on your device", "privacy_policy_body": "ToLive never uploads your selected videos to a server. Video conversion, cover generation, and Live Photo saving happen on your device. The app saves only your language preference and doesn’t collect, share, or sell personal data. You can revoke photo access at any time in iOS Settings.", "status": "On-device", "appearance": "Appearance", "system": "System", "light": "Light", "dark": "Dark",
            "error_no_video": "The selected item has no usable video.", "error_export": "This video can’t be converted.", "error_cover": "The cover image can’t be created.", "error_permission": "Allow ToLive to add photos.", "error_import": "Live Photo can’t be saved to Photos."
        ]
        let ja = [
            "convert": "変換", "discover": "見つける", "me": "マイページ", "free": "無料版",
            "select_video": "ビデオを選択", "local_only": "ビデオはこのデバイス内で処理されます", "original": "元のビデオ",
            "reselect": "選び直す", "preview": "Live Photo プレビュー", "loop": "ループ再生",
            "clip": "クリップ", "timeline_help": "左右にスワイプして移動。中央で移動、両端で長さを調整できます（1〜4秒）。開始：",
            "wallpaper_speed": "壁紙の再生速度", "wallpaper_speed_detail": "固定2秒・60fps", "wallpaper_speed_hint": "1×は最大2秒、1.5×は3秒、2×は4秒の内容を収めます。",
            "save": "Live Photo として保存", "save_live_photo": "Live Photo として保存", "export_wallpaper": "動く壁紙として書き出す", "wallpaper_hint": "ロック画面との互換性のため、動く壁紙は2秒・60fpsで出力します。", "creating": "Live Photo を作成中…", "saving": "写真に保存中…", "reading": "ビデオを読み込み中…",
            "local_processing": "デバイス内で処理 · アップロードなし", "saved": "写真に保存しました", "discover_title": "発見機能は準備中です", "discover_detail": "Live Photo のアイデアとツールを準備しています。",
            "account": "アカウント", "account_detail": "サインイン不要でローカル利用できます", "version": "バージョン", "settings": "設定", "language": "言語", "about": "ToLive について",
            "membership": "無料版を利用中", "privacy": "プライバシー", "privacy_detail": "ビデオはデバイス内でのみ処理されます", "privacy_policy_body": "ToLive は選択したビデオをサーバーにアップロードしません。変換、カバー生成、Live Photo の保存はすべてデバイス内で行われます。保存するのは言語設定のみで、個人データの収集、共有、販売は行いません。写真へのアクセス権は iOS の設定からいつでも取り消せます。", "status": "デバイス内処理", "appearance": "外観", "system": "システム設定", "light": "ライト", "dark": "ダーク",
            "error_no_video": "選択した項目に利用可能なビデオがありません。", "error_export": "このビデオは変換できません。", "error_cover": "カバー画像を作成できません。", "error_permission": "ToLive に写真の追加を許可してください。", "error_import": "Live Photo を写真に保存できません。"
        ]
        let ko = [
            "convert": "변환", "discover": "발견", "me": "나의", "free": "무료 버전",
            "select_video": "비디오 선택", "local_only": "비디오는 이 기기에서만 처리됩니다", "original": "원본",
            "reselect": "다시 선택", "preview": "Live Photo 미리보기", "loop": "반복 재생",
            "clip": "클립", "timeline_help": "좌우로 밀어 긴 영상을 탐색하세요. 가운데를 끌어 이동하고 양끝을 끌어 길이를 조절하세요(1~4초). 시작: ",
            "wallpaper_speed": "배경화면 재생 속도", "wallpaper_speed_detail": "고정 2초 · 60fps", "wallpaper_speed_hint": "1×는 최대 2초, 1.5×는 3초, 2×는 4초 분량을 담습니다.",
            "save": "Live Photo로 저장", "save_live_photo": "Live Photo로 저장", "export_wallpaper": "라이브 배경화면으로 내보내기", "wallpaper_hint": "잠금 화면 호환성을 위해 라이브 배경화면은 2초, 60fps로 출력됩니다.", "creating": "Live Photo 생성 중…", "saving": "사진에 저장 중…", "reading": "비디오 읽는 중…",
            "local_processing": "기기에서 처리 · 업로드 없음", "saved": "사진에 저장됨", "discover_title": "발견 기능은 준비 중입니다", "discover_detail": "더 많은 Live Photo 아이디어와 도구를 준비하고 있습니다.",
            "account": "계정", "account_detail": "로그인 없이 기기에서 사용할 수 있습니다", "version": "버전 정보", "settings": "설정", "language": "언어", "about": "ToLive 정보",
            "membership": "무료 버전 사용 중", "privacy": "개인정보", "privacy_detail": "비디오는 기기에서만 처리됩니다", "privacy_policy_body": "ToLive는 선택한 비디오를 서버에 업로드하지 않습니다. 비디오 변환, 커버 생성, Live Photo 저장은 모두 기기에서 처리됩니다. 앱은 언어 설정만 저장하며 개인 데이터를 수집, 공유 또는 판매하지 않습니다. 사진 접근 권한은 iOS 설정에서 언제든지 취소할 수 있습니다.", "status": "기기 내 처리", "appearance": "화면 모드", "system": "시스템 설정", "light": "라이트", "dark": "다크",
            "error_no_video": "선택한 항목에 사용할 수 있는 비디오가 없습니다.", "error_export": "이 비디오는 변환할 수 없습니다.", "error_cover": "커버 이미지를 만들 수 없습니다.", "error_permission": "ToLive의 사진 추가를 허용하세요.", "error_import": "Live Photo를 사진에 저장할 수 없습니다."
        ]
        let dictionary: [String: String]
        switch self {
        case .simplifiedChinese: dictionary = zh
        case .english: dictionary = en
        case .japanese: dictionary = ja
        case .korean: dictionary = ko
        }
        return dictionary[key] ?? zh[key] ?? key
    }
}
