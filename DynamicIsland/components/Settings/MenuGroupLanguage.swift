// Modified for Dynamic Island for Mac 1.3.9, 2026-12-28. See NOTICE.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

enum MenuGroupLanguage: String, CaseIterable, Codable {
    case system = "System", chinese = "简体中文", traditional = "繁體中文", english = "English", german = "Deutsch", japanese = "日本語", korean = "한국어"

    var resolved: Self {
        guard self == .system else { return self }
        let code = Locale.preferredLanguages.first ?? "zh-Hans"
        if code.hasPrefix("zh") { return code.contains("Hant") || code.contains("TW") || code.contains("HK") ? .traditional : .chinese }
        if code.hasPrefix("ja") { return .japanese }
        if code.hasPrefix("de") { return .german }
        if code.hasPrefix("ko") { return .korean }
        return .english
    }

    func translate(_ key: String) -> String {
        switch resolved {
        case .system, .chinese: return key
        case .traditional: return key.applyingTransform(StringTransform("Simplified-Traditional"), reverse: false) ?? key
        case .english: return Self.labels[key]?[1] ?? key
        case .german: return Self.labels[key]?[2] ?? key
        case .japanese: return Self.labels[key]?[3] ?? key
        case .korean: return Self.labels[key]?[4] ?? key
        }
    }

    private static let labels: [String: [String]] = {
        let table = """
菜单栏分组|Menu Bar Groups|Menüleistengruppen|メニューバーのグループ|메뉴 막대 그룹
菜单栏设置|Menu Bar Settings|Menüleisteneinstellungen|メニューバー設定|메뉴 막대 설정
菜单栏设置…|Menu Bar Settings…|Menüleisteneinstellungen…|メニューバー設定…|메뉴 막대 설정…
启用菜单栏分组|Enable groups|Gruppen aktivieren|グループを有効化|그룹 활성화
仅在系统菜单栏显示，关闭后保留配置|Menu bar only. Turning off keeps your setup.|Nur Menüleiste. Einstellungen bleiben erhalten.|メニューバーのみに表示。オフでも設定を保持します。|메뉴 막대에만 표시되며 꺼도 설정이 유지됩니다.
折叠菜单栏图标|Fold menu bar icons|Menüleistensymbole einklappen|メニューバーのアイコンを折りたたむ|메뉴 막대 아이콘 접기
二级折叠|Two-level folding|Zweistufig einklappen|2 段階で折りたたむ|2단계 접기
一级自动收起|Auto-hide favorites|Häufige automatisch ausblenden|よく使う項目を自動的に隠す|자주 쓰는 아이콘 자동 숨기기
自动收起|Auto-hide icons|Symbole automatisch ausblenden|アイコンを自動的に隠す|아이콘 자동 숨기기
仅常用区自动收起。展开全部后保持显示。|Only favorites hide automatically. Showing all icons keeps them visible.|Nur häufige Symbole werden automatisch ausgeblendet. Wenn alle eingeblendet sind, bleiben sie sichtbar.|よく使う項目だけを自動で隠します。すべて表示すると開いたままになります。|자주 쓰는 아이콘만 자동으로 숨깁니다. 모두 펼치면 계속 표시됩니다.
点箭头展开图标后开始计时。|The timer starts when you click the arrow to show the icons.|Die Zeit läuft, sobald du die Symbole über den Pfeil einblendest.|矢印をクリックしてアイコンを表示すると、タイマーが始まります。|화살표를 눌러 아이콘을 펼치면 타이머가 시작됩니다.
常用|Favorites|Häufig|よく使う|자주 사용
常驻|Pinned|Fixiert|常に表示|항상 표시
二级|More|Weitere|その他|기타
展开常用图标|Show favorites|Häufige anzeigen|よく使う項目を表示|자주 쓰는 아이콘 보기
只看常用图标|Show favorites only|Nur häufige anzeigen|よく使う項目のみ|자주 쓰는 아이콘만
展开全部图标|Show all icons|Alle Symbole anzeigen|すべて表示|모두 보기
点竖线显示全部。按住 ⌘，把常用图标拖到竖线和箭头之间。再点竖线只看常用。|Click the divider to show all. ⌘-drag favorites between it and the arrow. Click it again to show favorites only.|Mit ⌘ sortieren. Pfeil für häufige Symbole, Trennlinie für weitere. ⌥-Klick auf den Pfeil zeigt alle.|⌘ ドラッグで並べ替え。矢印でよく使う項目、縦線でその他、⌥ クリックですべて表示。|⌘ 드래그로 정렬합니다. 화살표는 자주 쓰는 항목, 구분선은 기타, ⌥ 클릭은 모두 표시합니다.
展开图标|Show icons|Einblenden|展開|펼치기
收起图标|Fold icons|Einklappen|折りたたむ|접기
按住 ⌘ 拖动图标。单箭头收起左侧和系统双箭头中的图标，右侧保留。|⌘-drag icons. The single arrow folds the left side, including system overflow, and keeps the right side.|Mit ⌘ ziehen. Der Pfeil blendet die Symbole links davon ein und aus.|⌘ でドラッグ。矢印で左側のアイコンを開閉し、右側は残します。|⌘로 드래그하세요. 화살표를 누르면 왼쪽 아이콘만 접거나 펼칩니다.
按住 ⌘ 将图标拖到分隔线左侧，点箭头收起或展开。|⌘-drag icons left of the divider. Click the arrow to fold or show them.|Mit ⌘ nach links ziehen. Mit dem Pfeil ein- und ausblenden.|⌘ で区切り線の左にドラッグし、矢印で開閉します。|⌘로 구분선 왼쪽에 놓고 화살표로 접거나 펼치세요.
按住 ⌘，把分隔线拖到箭头左侧。|⌘-drag the divider to the left of the arrow.|Trenner mit ⌘ links vom Pfeil platzieren.|⌘ で区切り線を矢印の左に移動します。|⌘로 구분선을 화살표 왼쪽으로 옮기세요.
请允许 Dynamic Island for Mac 使用辅助功能来读取菜单栏位置。|Allow Accessibility for Dynamic Island for Mac to read menu bar positions.|Bedienungshilfen erlauben, um Symbolpositionen zu lesen.|アイコンの位置を読むにはアクセシビリティを許可してください。|위치를 읽도록 손쉬운 사용을 허용하세요.
屏幕录制或共享中|Screen recording or sharing|Bildschirmaufnahme oder -freigabe|画面の収録または共有中|화면 기록 또는 공유 중
摄像头使用中|Camera in use|Kamera aktiv|カメラ使用中|카메라 사용 중
麦克风使用中|Microphone in use|Mikrofon aktiv|マイク使用中|마이크 사용 중
正在收起…|Folding…|Einklappen…|折りたたみ中…|접는 중…
未找到箭头，请先展开系统菜单栏。|Arrow not found. Show the menu bar first.|Pfeil nicht gefunden. Menüleiste einblenden.|先にメニューバーを表示してください。|먼저 메뉴 막대를 표시하세요.
请从「应用程序」文件夹运行后再折叠。|Run from Applications to fold icons.|Aus Programme starten.|アプリケーションから起動してください。|응용 프로그램 폴더에서 실행하세요.
系统未能折叠菜单栏，已保持展开。|macOS could not fold these icons. The bar remains open.|Menüleiste konnte nicht eingeklappt werden.|折りたためないため展開状態を維持します。|접을 수 없어 펼쳐 두었습니다.
菜单栏位置已变动，请重试。|The menu bar layout changed. Try again.|Position geändert. Erneut versuchen.|メニューバーの位置が変わりました。再試行してください。|메뉴 막대가 변경되었습니다. 다시 시도하세요.
右侧有图标无法保留，已自动展开。|An icon on the right could not stay visible. The bar was expanded.|Ein Symbol rechts konnte nicht sichtbar bleiben. Die Leiste wurde eingeblendet.|右側のアイコンを表示できないため展開しました。|오른쪽 아이콘을 표시할 수 없어 자동으로 펼쳤습니다。
通用|General|Allgemein|一般|일반
高级|Advanced|Erweitert|詳細|고급
数据|Data|Daten|データ|데이터
语言|Language|Sprache|言語|언어
跟随系统|System default|Systemstandard|システム設定|시스템 기본값
浏览器|Browser|Browser|ブラウザ|브라우저
悬停延迟|Hover delay|Verzögerung|表示までの時間|마우스 오버 지연
立即|Instant|Sofort|すぐに|즉시
毫秒|ms|ms|ミリ秒|밀리초
未固定时，组内所有应用退出后自动隐藏。|Unpinned groups hide when all their apps quit.|Ohne Anheften wird die Gruppe ausgeblendet, wenn alle Apps beendet sind.|固定しない場合、すべてのアプリを終了するとグループが隠れます。|고정하지 않으면 모든 앱 종료 시 그룹이 숨겨집니다.
独立应用未运行时|Standalone app stopped|Einzelne App beendet|単独のアプリが終了したとき|개별 앱이 실행되지 않을 때
悬停展开分组，移出收起|Open and close groups on hover|Gruppen beim Überfahren öffnen und schließen|ポインタの移動でグループを開閉|커서를 올려 그룹 열기, 벗어나면 닫기
读取程序坞未读角标|Read unread badges from Dock|Ungelesene Mitteilungen im Dock lesen|Dock の未読バッジを取得|Dock에서 읽지 않은 배지 가져오기
按住 ⇧ 多选后点文件夹图标即可组建分组。按住 ⌘ 拖动菜单栏图标可调整顺序。|Shift-select items and click the folder to group them. Command-drag menu bar icons to reorder.|Mit ⇧ mehrere Einträge auswählen und zum Gruppieren den Ordner anklicken. Symbole mit ⌘ verschieben.|⇧ で複数選択し、フォルダを押してグループ化。⌘ を押しながらドラッグして並べ替えます。|⇧로 여러 항목을 선택한 뒤 폴더를 눌러 그룹화하세요. ⌘를 누른 채 드래그하여 정렬하세요.
启动与交互|Startup & interaction|Start und Interaktion|起動と操作|시작 및 동작
启动时打开分组设置|Show settings on startup|Einstellungen beim Start zeigen|起動時にグループ設定を表示|시작할 때 그룹 설정 열기
打开分组设置|Open group settings|Gruppeneinstellungen öffnen|グループ設定を開く|그룹 설정 열기
启用菜单栏分组及全局快捷键后可用|Enable groups and global shortcuts first.|Gruppen und globale Kurzbefehle aktivieren.|グループとグローバルショートカットを有効にしてください。|그룹과 전역 단축키를 먼저 켜세요.
再次点按前台应用时隐藏窗口|Click the active app again to hide it|Aktive App bei erneutem Klick ausblenden|もう一度クリックしてアプリを隠す|활성 앱을 다시 클릭하면 가리기
显示运行指示点|Show running indicator|Aktivitätsanzeige einblenden|実行中のインジケータを表示|실행 중 표시
图标与通知|Icons & notifications|Symbole und Mitteilungen|アイコンと通知|아이콘 및 알림
默认图标大小|Default icon size|Standardgröße|既定のアイコンサイズ|기본 아이콘 크기
刷新间隔|Refresh interval|Aktualisierungsintervall|更新間隔|새로 고침 간격
仅在交互时|On interaction|Nur bei Interaktion|操作時のみ|상호작용할 때만
新未读提醒|Unread animation|Hinweis bei Mitteilungen|未読アニメーション|새 알림 효과
没有未读时|When no unread items|Ohne Mitteilungen|未読がないとき|읽지 않은 항목이 없을 때
未运行时|When not running|Wenn nicht aktiv|未起動時|실행 중이 아닐 때
菜单栏找不到图标？|Missing icons?|Symbole fehlen?|アイコンが見つからない場合|아이콘이 안 보이나요?
打开系统菜单栏设置…|Open Menu Bar settings…|Menüleisteneinstellungen öffnen…|メニューバー設定を開く…|메뉴 막대 설정 열기…
请检查系统是否允许 Dynamic Island for Mac 显示菜单栏项目，并确认有足够的显示空间。|Allow Dynamic Island for Mac in Menu Bar settings and check for available space.|Dynamic Island for Mac in den Menüleisteneinstellungen erlauben und Platz prüfen.|Dynamic Island for Mac の表示許可とメニューバーの空き領域を確認してください。|Dynamic Island for Mac의 메뉴 막대 권한과 빈 공간을 확인하세요.
配置备份|Backups|Sicherungen|バックアップ|백업
上次配置无法读取，已载入可用的备份或预设。|Settings unreadable. Loaded a backup or presets.|Konfiguration unlesbar. Sicherung oder Vorgaben geladen.|設定を読み込めず、バックアップまたは既定値を使用中です。|설정을 읽을 수 없어 백업 또는 기본값을 불러왔습니다.
导出配置…|Export settings…|Einstellungen exportieren…|設定を書き出す…|설정 내보내기…
导入配置…|Import settings…|Einstellungen importieren…|設定を読み込む…|설정 가져오기…
导出失败，请选择可写入的位置。|Export failed. Choose a writable location.|Export fehlgeschlagen. Speicherort prüfen.|書き出せません。保存場所を確認してください。|내보내기에 실패했습니다. 저장 위치를 확인하세요.
文件格式不兼容或已损坏，未覆盖当前配置。|Invalid file. Your settings were preserved.|Ungültige Datei. Einstellungen beibehalten.|無効なファイルです。設定は変更されていません。|잘못된 파일입니다. 기존 설정이 유지됩니다.
恢复上一次自动备份…|Restore last backup…|Letzte Sicherung wiederherstellen…|前回のバックアップを復元…|마지막 백업 복원…
每次启动后首次修改前、移除项目或导入前自动备份。导出文件含应用及文件夹路径、自定义图标，不含未读数。|Backups precede the first edit, removal or import. Exports include paths and icons but omit unread counts.|Sicherung vor erster Änderung, Entfernen oder Import. Export enthält Pfade und Symbole, keine Zähler.|初回変更、削除、読み込み前に自動保存します。パスとアイコンを含み、未読数は含みません。|첫 수정, 삭제 또는 가져오기 전에 백업합니다. 경로와 아이콘이 포함되며 미확인 개수는 제외됩니다.
只读命令行|Read-only commands|Lesebefehle|読み取り専用コマンド|읽기 전용 명령어
查看项目列表与未读状态|List items and query unread status|Einträge und ungelesene Mitteilungen abfragen|項目と未読状況を確認|항목 및 읽지 않음 상태 보기
恢复菜单栏配置？|Restore menu bar settings?|Einstellungen wiederherstellen?|設定を復元しますか？|메뉴 막대 설정을 복원할까요?
恢复|Restore|Wiederherstellen|復元|복원
已恢复分组与偏好，之前的配置已备份。|Restored. Previous settings backed up.|Wiederhergestellt. Vorige Einstellungen gesichert.|復元し、以前の設定を保存しました。|복원했습니다. 이전 설정을 백업했습니다.
无法读取备份。当前配置已保留。|Could not read the backup. Settings preserved.|Sicherung unlesbar. Einstellungen beibehalten.|読み込めません。現在の設定を保持しました。|백업을 읽을 수 없습니다. 설정이 유지됩니다.
仅替换菜单栏分组、图标与相关偏好。恢复前会备份当前配置。|Only menu bar settings will change. Current settings will be backed up.|Nur Menüleisteneinstellungen werden ersetzt. Die aktuellen werden gesichert.|メニューバーの設定のみ置換します。現在の設定は保存されます。|메뉴 막대 설정만 교체하며 기존 설정은 백업합니다.
只读取程序坞提供的角标，不读取消息内容。|Reads Dock badges only. Messages stay private.|Nur Dock-Kennzeichen, keine Nachrichteninhalte.|Dock のバッジのみを取得します。|Dock 배지만 읽습니다. 메시지 내용은 읽지 않습니다.
未读角标与废纸篓需要辅助功能权限。|Badges and Trash require Accessibility.|Kennzeichen und Papierkorb benötigen Bedienungshilfen.|バッジとゴミ箱にアクセシビリティが必要です。|배지 및 휴지통에 손쉬운 사용 권한이 필요합니다.
如何开启|How to enable|Anleitung|有効にする|활성화 방법
允许辅助功能|Allow Accessibility|Bedienungshilfen erlauben|アクセシビリティを許可|손쉬운 사용 허용
检查权限|Check access|Prüfen|権限を確認|권한 확인
前往设置|Open Settings|Einstellungen|設定を開く|설정 열기
菜单栏图标|Menu bar icons|Menüleistensymbole|メニューバーアイコン|메뉴 막대 아이콘
组内项目|Group items|Gruppeneinträge|グループ項目|그룹 항목
添加应用|Add apps|Apps hinzufügen|アプリを追加|앱 추가
添加应用或将应用拖到这里|Add or drop apps here|Apps hier hinzufügen oder ablegen|アプリを追加またはドロップ|앱을 추가하거나 여기로 드래그하세요
移除选中的项目？|Remove selected items?|Auswahl entfernen?|選択項目を削除しますか？|선택 항목을 제거할까요?
会移除分组中的子项。磁盘上的应用、文件夹和文件均会保留。|Includes subgroups. Apps and files remain on disk.|Enthält Untergruppen. Apps und Dateien bleiben erhalten.|子項目も削除します。ディスク上のものは残ります。|하위 항목도 제거합니다. 앱과 파일은 유지됩니다.
请选择有效的 Mac 应用|Choose a valid Mac app|Gültige Mac-App auswählen|Mac アプリを選択してください|유효한 Mac 앱을 선택하세요
拖动调整顺序|Drag to reorder|Zum Sortieren ziehen|ドラッグで並べ替え|드래그하여 재정렬
编辑…|Edit…|Bearbeiten…|編集…|편집…
取消固定|Unpin|Lösen|固定を解除|고정 해제
固定到菜单栏|Pin to menu bar|An Menüleiste anheften|メニューバーに固定|메뉴 막대에 고정
移到|Move to|Bewegen nach|移動先|이동
菜单栏顶层|Menu bar|Menüleiste|メニューバー|메뉴 막대
移除…|Remove…|Entfernen…|削除…|제거…
添加应用…|Add apps…|Apps hinzufügen…|アプリを追加…|앱 추가…
添加文件夹…|Add folder…|Ordner hinzufügen…|フォルダを追加…|폴더 추가…
添加废纸篓|Add Trash|Papierkorb hinzufügen|ゴミ箱を追加|휴지통 추가
废纸篓|Trash|Papierkorb|ゴミ箱|휴지통
添加项目|Add item|Eintrag hinzufügen|項目を追加|항목 추가
移除项目|Remove items|Einträge entfernen|項目を削除|항목 제거
新分组|New group|Neue Gruppe|新規グループ|새 그룹
新子组|New subgroup|Neue Untergruppe|新規サブグループ|새 하위 그룹
新建分组或将选中项目编组|Create a group from selection|Aus Auswahl Gruppe erstellen|選択項目をグループ化|선택 항목으로 그룹 만들기
取消选择|Clear selection|Auswahl aufheben|選択を解除|선택 해제
添加|Add|Hinzufügen|追加|추가
移除|Remove|Entfernen|削除|제거
取消|Cancel|Abbrechen|キャンセル|취소
好|OK|OK|OK|확인
返回上一级|Back|Zurück|戻る|뒤로
名称|Name|Name|名前|이름
应用分组|App group|App-Gruppe|アプリグループ|앱 그룹
快捷入口|Shortcut|Kurzbefehl|ショートカット|바로가기
应用图标|App icon|App-Symbol|アプリアイコン|앱 아이콘
分组选项|Group options|Gruppenoptionen|グループオプション|그룹 옵션
设置|Settings|Einstellungen|設定|설정
应用|Apps|Apps|アプリ|앱
上传…|Upload…|Hochladen…|アップロード…|업로드…
图标大小|Icon size|Symbolgröße|アイコンサイズ|아이콘 크기
跟随全局|Use defaults|Standard|全体設定|기본 설정
透明底单色图标|Monochrome icon on transparent background|Einfarbig ohne Hintergrund|背景透過の単色アイコン|투명 배경 단색 아이콘
为空时淡化图标|Dim when empty|Wenn leer abblenden|空のときに薄く表示|비어 있을 때 흐리게
更改自动保存|Saved automatically|Automatisch gesichert|自動保存|자동 저장
完成|Done|Fertig|完了|완료
无法使用该图标|Invalid icon|Ungültiges Symbol|無効なアイコン|잘못된 아이콘
请选择有效的 SVG、PNG、JPEG、TIFF 或 ICNS 图像。|Choose an SVG, PNG, JPEG, TIFF or ICNS image.|SVG, PNG, JPEG, TIFF oder ICNS auswählen.|SVG、PNG、JPEG、TIFF または ICNS を選択してください。|SVG, PNG, JPEG, TIFF 또는 ICNS를 선택하세요.
角标样式|Badge style|Kennzeichenstil|バッジスタイル|배지 스타일
图标微调|Fine-tune icon|Symbol anpassen|アイコン微調整|아이콘 조정
缩放|Scale|Größe|倍率|크기
上下位置|Vertical offset|Höhe|上下位置|세로 위치
居中|Center|Mitte|中央|가운데
点|pt|pt|pt|pt
重置|Reset|Zurücksetzen|リセット|재설정
效果预览|Preview|Vorschau|プレビュー|미리보기
显示未读数量|Show unread count|Anzahl anzeigen|未読数を表示|읽지 않은 개수 표시
强调色|Highlight color|Akzentfarbe|強調色|강조 색상
自选颜色|Custom color|Eigene Farbe|カスタムカラー|사용자 지정 색상
显示无数字的未读圆点|Show unread dot without a number|Punkt ohne Zahl anzeigen|数字なしの未読を表示|숫자 없는 알림 점 표시
推荐图标|Suggested icons|Vorschläge|おすすめのアイコン|추천 아이콘
原始图标|Original|Original|オリジナル|원본
上传自定义图标…|Upload custom icon…|Symbol hochladen…|カスタムアイコンをアップロード…|사용자 아이콘 업로드…
使用图标|Use icon|Symbol verwenden|使用する|아이콘 사용
尚未添加应用|No apps yet|Noch keine Apps|アプリがありません|앱이 없습니다
打开|Open|Öffnen|開く|열기
显示|Show|Einblenden|表示|표시
隐藏|Hide|Ausblenden|隠す|가리기
在访达中显示|Show in Finder|Im Finder zeigen|Finder で表示|Finder에서 보기
清倒废纸篓…|Empty Trash…|Papierkorb entleeren…|ゴミ箱を空にする…|휴지통 비우기…
清倒废纸篓|Empty Trash|Papierkorb entleeren|ゴミ箱を空にする|휴지통 비우기
清倒废纸篓？|Empty Trash?|Papierkorb entleeren?|ゴミ箱を空にしますか？|휴지통을 비울까요?
此操作会永久删除废纸篓中的所有项目，无法撤销。|This permanently deletes all items in the Trash.|Alle Objekte im Papierkorb werden endgültig gelöscht.|ゴミ箱内のすべての項目を完全に削除します。|휴지통의 모든 항목을 영구 삭제합니다.
关闭未读角标|Turn off badges|Kennzeichen ausschalten|バッジをオフ|배지 끄기
开启未读角标|Turn on badges|Kennzeichen einschalten|バッジをオン|배지 켜기
关闭菜单栏分组|Turn off menu bar groups|Menüleistengruppen deaktivieren|グループを無効化|메뉴 막대 그룹 끄기
请检查辅助功能权限，或在程序坞中打开废纸篓。|Check Accessibility or open Trash in the Dock.|Bedienungshilfen prüfen oder Papierkorb im Dock öffnen.|権限を確認するか、Dock でゴミ箱を開いてください。|권한을 확인하거나 Dock에서 휴지통을 여세요.
无法打开文件夹，请检查位置。|Cannot open folder. Check the path.|Ordner nicht verfügbar. Pfad prüfen.|フォルダの場所を確認してください。|폴더 위치를 확인하세요.
找不到应用，请重新添加。|App not found. Add it again.|App nicht gefunden. Erneut hinzufügen.|アプリを追加し直してください。|앱을 다시 추가하세요.
打开失败，请检查应用是否可用。|Cannot open the app.|App konnte nicht geöffnet werden.|アプリを開けません。|앱을 열 수 없습니다.
小|Small|Klein|小|작게
标准|Normal|Normal|標準|보통
大|Large|Groß|大|크게
始终显示|Always show|Immer anzeigen|常に表示|항상 표시
淡化|Dim|Abblenden|薄く表示|흐리게
数字|Text|Zahl|数字|숫자
圆点|Dot|Punkt|ドット|점
圆形|Circle|Kreis|円|원형
无|None|Keine|なし|없음
轻柔呼吸|Gentle pulse|Sanfter Puls|パルス|부드럽게
闪烁|Blink|Blinken|点滅|깜박임
双闪|Double blink|Doppelblinken|二重点滅|두 번 깜박임
聊天|Chat|Chat|チャット|채팅
开发|Code|Code|開発|개발
办公|Work|Arbeit|仕事|업무
设计|Design|Design|デザイン|디자인
影音|Media|Medien|メディア|미디어
阅读|Read|Lesen|読書|읽기
游戏|Games|Spiele|ゲーム|게임
工具|Tools|Tools|ツール|도구
收藏|Stars|Favorit|お気に入り|즐겨찾기
退出|Quit|Beenden|終了|종료
启用|Enable|Aktivieren|有効化|활성화
编辑|Edit|Bearbeiten|編集|편집
秒|s|s|秒|초
项|items|Objekte|項目|개
已选|Selected|Auswahl|選択済み|선택
系统设置 → 隐私与安全性 → 辅助功能 → 打开 Dynamic Island for Mac，按系统提示确认后返回。|System Settings → Privacy & Security → Accessibility → Allow Dynamic Island for Mac. Confirm and return.|Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen → Dynamic Island for Mac aktivieren und bestätigen.|システム設定 → プライバシーとセキュリティ → アクセシビリティ → Dynamic Island for Mac を許可し、確認して戻ります。|시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용 → Dynamic Island for Mac 허용 후 돌아오세요.
"""
        let rows = table.split(separator: "\n").map { $0.components(separatedBy: "|") }
        return Dictionary(uniqueKeysWithValues: rows.filter { $0.count == 5 }.map { ($0[0], $0) })
    }()
}

@MainActor
func menuText(_ key: String) -> String {
    (MenuGroupsStore.shared.config.language ?? .chinese).translate(key)
}
