import SwiftUI
import UIKit
import CryptoKit

/// A session-only content gate. The public surface never receives library data.
@MainActor
final class AppPasscodeLock: ObservableObject {
    @Published private(set) var isUnlocked = false
    @Published private(set) var isActive = false
    @Published private(set) var isPromptPresented = false
    @Published private(set) var hasError = false
    var visibilityChanged: ((Bool) -> Void)?

    private let phraseDigest: String

    init(phraseDigest: String? = nil) {
        self.phraseDigest = phraseDigest ?? Bundle.main.object(forInfoDictionaryKey: "VYuContentPhraseDigest") as? String ?? ""
    }

    private weak var appWindow: UIWindow?
    private var lockWindow: UIWindow?
    private var observers: [NSObjectProtocol] = []

    func showPrompt() {
        guard isActive, !isUnlocked else { return }
        hasError = false
        isPromptPresented = true
    }

    func cancelPrompt() {
        isPromptPresented = false
        hasError = false
    }

    func submit(_ phrase: String) {
        guard isActive, !isUnlocked, isPromptPresented else { return }
        // A fixed local phrase, as requested. Store no entered phrase or unlocked session.
        let normalized = phrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized.utf8.count <= 64 else { hasError = true; return }
        let digest = SHA256.hash(data: Data(normalized.utf8)).map { String(format: "%02x", $0) }.joined()
        guard digest == phraseDigest else {
            hasError = true
            return
        }
        isUnlocked = true
        cancelPrompt()
        updateWindow()
    }

    func hideContent() {
        isUnlocked = false
        cancelPrompt()
        updateWindow()
    }

    func sceneChanged(to state: UIScene.ActivationState) {
        isActive = state == .foregroundActive
        if !isActive { cancelPrompt() }
        // Backgrounding covers the interface but keeps this process's access session.
        // A fresh controller starts concealed; no unlocked state is persisted.
        updateWindow()
    }

    func attach(to window: UIWindow) {
        guard appWindow !== window, let scene = window.windowScene else { return }
        detach()
        appWindow = window
        let cover = UIWindow(windowScene: scene)
        cover.windowLevel = .alert + 1
        let host = UIHostingController(rootView: ConcealedContentView(lock: self))
        host.view.accessibilityViewIsModal = true
        cover.rootViewController = host
        lockWindow = cover
        let notifications: [(Notification.Name, UIScene.ActivationState)] = [
            (UIScene.willDeactivateNotification, .foregroundInactive),
            (UIScene.didEnterBackgroundNotification, .background),
            (UIScene.didActivateNotification, .foregroundActive)
        ]
        for (name, state) in notifications {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: scene, queue: .main) { [weak self] _ in
                // UIKit delivers scene lifecycle notifications on the main thread.
                MainActor.assumeIsolated { self?.sceneChanged(to: state) }
            })
        }
        sceneChanged(to: scene.activationState)
    }

    func detach() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        appWindow?.accessibilityElementsHidden = false
        lockWindow?.isHidden = true
        lockWindow?.rootViewController = nil
        lockWindow = nil
        appWindow = nil
    }

    private func updateWindow() {
        let shouldCover = !isUnlocked || !isActive
        visibilityChanged?(!shouldCover)
        guard let appWindow, let lockWindow else { return }
        appWindow.accessibilityElementsHidden = shouldCover
        if shouldCover {
            if lockWindow.isHidden {
                appWindow.endEditing(true)
                lockWindow.makeKeyAndVisible()
            }
        } else if !lockWindow.isHidden {
            lockWindow.isHidden = true
            appWindow.makeKey()
        }
    }
}

/// A separate window covers sheets and players too, including the app-switcher snapshot.
struct AppPasscodeWindowAnchor: UIViewRepresentable {
    let lock: AppPasscodeLock

    func makeUIView(context: Context) -> AnchorView { AnchorView(lock: lock) }
    func updateUIView(_ uiView: AnchorView, context: Context) {}
    static func dismantleUIView(_ uiView: AnchorView, coordinator: ()) { uiView.lock.detach() }

    final class AnchorView: UIView {
        let lock: AppPasscodeLock
        init(lock: AppPasscodeLock) {
            self.lock = lock
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            // SwiftUI mounts this anchor during a view update. Creating a hosting
            // controller and publishing lock state here reenters that update.
            // Wait until mounting finishes, and ignore stale window attachments.
            guard let window else { return }
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                self.lock.attach(to: window)
            }
        }
    }
}

/// The lobby uses only bundled display data. It never reads the user's library.
private struct LobbyGame: Identifiable {
    let id: String
    let symbol: String
    let genre: String
    let subtitle: String
    let color: Color

    static let catalog = [
        LobbyGame(id: "星际快递", symbol: "🚀", genre: "街机", subtitle: "穿过陨石带，准时送达", color: .indigo),
        LobbyGame(id: "西瓜碰碰乐", symbol: "🍉", genre: "益智", subtitle: "小水果也能合成大西瓜", color: .mint),
        LobbyGame(id: "喵喵面包房", symbol: "🥐", genre: "经营", subtitle: "开一家街角小店", color: .orange),
        LobbyGame(id: "企鹅滑雪场", symbol: "🐧", genre: "街机", subtitle: "一路滑到山脚下", color: .cyan),
        LobbyGame(id: "糖果方阵", symbol: "🍬", genre: "益智", subtitle: "连成一排就能消除", color: .pink),
        LobbyGame(id: "海岛农场", symbol: "🏝️", genre: "经营", subtitle: "种下第一棵椰子树", color: .green),
        LobbyGame(id: "弯道冲刺", symbol: "🏎️", genre: "街机", subtitle: "漂移过弯，刷新纪录", color: .red),
        LobbyGame(id: "小狗找骨头", symbol: "🐶", genre: "益智", subtitle: "画出最短路线", color: .yellow)
    ]

    var tile: some View {
        Text(symbol).font(.system(size: 35))
            .frame(width: 60, height: 60)
            .background(LinearGradient(colors: [color.opacity(0.26), color.opacity(0.75)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct ConcealedContentView: View {
    @ObservedObject var lock: AppPasscodeLock
    @State private var tab = 0
    @State private var genre = "全部"
    @State private var selected: LobbyGame?
    private let labels = ["大厅", "排行", "最近玩过"]
    private let icons = ["gamecontroller.fill", "trophy.fill", "clock.fill"]

    var body: some View {
        TabView(selection: $tab) {
            ForEach(0..<3) { index in
                NavigationStack {
                    Group {
                        if index == 2 {
                            ContentUnavailableView("还没玩过游戏", systemImage: "gamecontroller",
                                                   description: Text("玩过的小游戏会出现在这里"))
                        } else {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 20) {
                                    if index == 0 { featured; categories }
                                    Text(index == 0 ? "热门推荐" : "人气榜").font(.title3.bold())
                                    gameList(ranked: index == 1)
                                }
                                .frame(maxWidth: 640).padding(.horizontal, 20).padding(.vertical, 10)
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .background(Color(uiColor: .systemGroupedBackground))
                    .toolbar {
                        ToolbarItem(placement: .principal) {
                            Text("小游戏").font(.headline)
                                .padding(.horizontal, 32).padding(.vertical, 12)
                                .contentShape(Rectangle())
                                .onLongPressGesture(minimumDuration: 2) { lock.showPrompt() }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction(named: Text("输入指令")) { lock.showPrompt() }
                                .accessibilityIdentifier("concealedTitle")
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                }
                .tabItem { Label(labels[index], systemImage: icons[index]) }.tag(index)
            }
        }
        .tint(.indigo)
        .accessibilityIdentifier("concealedContent")
        .sheet(item: $selected) { game in GameLaunchView(game: game) }
        .sheet(isPresented: Binding(get: { lock.isPromptPresented }, set: { if !$0 { lock.cancelPrompt() } })) {
            ContentPhraseSheet(lock: lock)
        }
        .onChange(of: lock.isUnlocked) { _, _ in tab = 0; genre = "全部"; selected = nil }
    }

    private var featured: some View {
        let game = LobbyGame.catalog[0]
        return Button { selected = game } label: {
            HStack {
                VStack(alignment: .leading, spacing: 10) {
                    Label("今日精选", systemImage: "sparkles").font(.caption.bold()).foregroundStyle(.mint)
                    Text(game.id).font(.largeTitle.bold())
                    Text("立即玩  ▶").font(.subheadline.bold()).foregroundStyle(.indigo)
                        .padding(.horizontal, 18).padding(.vertical, 9).background(.white, in: Capsule())
                }
                Spacer(minLength: 0)
                Text(game.symbol).font(.system(size: 84)).rotationEffect(.degrees(-12))
                    .shadow(color: .purple, radius: 15).accessibilityHidden(true)
            }
            .padding(22).foregroundStyle(.white)
            .background {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.12, green: 0.09, blue: 0.45), .indigo, .blue],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Canvas { context, size in
                        for i in 0..<45 {
                            let x = size.width * CGFloat((i * 37) % 101) / 100
                            let y = size.height * CGFloat((i * 61) % 97) / 96
                            let d = CGFloat(i % 3 + 1)
                            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)), with: .color(.white.opacity(0.5)))
                        }
                        context.stroke(Path(ellipseIn: CGRect(x: size.width * 0.48, y: 28, width: size.width * 0.6, height: 100)),
                                       with: .color(.white.opacity(0.22)), lineWidth: 1)
                    }.rotationEffect(.degrees(-15))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24))
        }.buttonStyle(.plain).accessibilityIdentifier("featuredGame")
    }

    private var categories: some View {
        HStack {
            ForEach(["全部", "益智", "街机", "经营"], id: \.self) { value in
                Button { genre = value } label: {
                    Text(value).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 38)
                        .foregroundStyle(genre == value ? Color.white : Color.primary)
                        .background(genre == value ? Color.indigo : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(genre == value ? .isSelected : [])
            }
        }
    }

    private func gameList(ranked: Bool) -> some View {
        VStack(spacing: 18) {
            ForEach(Array(LobbyGame.catalog.enumerated()), id: \.element.id) { index, game in
                if ranked || (index != 0 && (genre == "全部" || game.genre == genre)) {
                    Button { selected = game } label: {
                        HStack(spacing: 12) {
                            if ranked {
                                Text(String(index + 1)).font(.headline.italic()).frame(width: 18)
                                    .foregroundStyle(index < 3 ? Color.orange : Color.secondary)
                            }
                            game.tile
                            VStack(alignment: .leading, spacing: 5) {
                                Text(game.id).font(.headline)
                                Text(game.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Text("开玩").font(.subheadline.bold()).foregroundStyle(.indigo)
                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .background(.indigo.opacity(0.11), in: Capsule())
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

private struct GameLaunchView: View {
    let game: LobbyGame
    @Environment(\.dismiss) private var dismiss
    @State private var attempt = 0
    @State private var failed = false

    var body: some View {
        VStack(spacing: 16) {
            game.tile
            Text(game.id).font(.headline)
            if failed {
                Text(attempt == 0 ? "游戏资源加载失败，请稍后重试" : "仍然无法加载，请稍后再试").font(.subheadline).foregroundStyle(.secondary)
                Button("重新加载") { failed = false; attempt += 1 }.buttonStyle(.borderedProminent)
            } else {
                ProgressView("正在加载游戏…")
            }
            Button("返回大厅") { dismiss() }
        }
        .tint(.indigo)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .task(id: attempt) {
            do { try await Task.sleep(for: .milliseconds(1100)) } catch { return }
            failed = true
        }
    }
}

private struct ContentPhraseSheet: View {
    @ObservedObject var lock: AppPasscodeLock
    @State private var phrase = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                SecureField("输入指令", text: $phrase)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.go)
                    .focused($focused)
                    .accessibilityIdentifier("contentPhraseInput")
                    .onSubmit(submit)
                Text(lock.hasError ? "未能打开，请重试" : " ")
                    .font(.footnote).foregroundStyle(.red)
                    .accessibilityIdentifier("contentPhraseError")
            }
            .padding(24)
            .navigationTitle("游戏指令")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { phrase = ""; lock.cancelPrompt() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("打开", action: submit).disabled(phrase.isEmpty)
                        .accessibilityIdentifier("submitContentPhrase")
                }
            }
        }
        .presentationDetents([.height(220)])
        .onAppear { focused = true }
        .onDisappear { phrase = "" }
    }

    private func submit() {
        lock.submit(phrase)
        phrase = ""
    }
}
