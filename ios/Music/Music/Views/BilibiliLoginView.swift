// 用途：App 内 WKWebView 登录 B 站。登录成功后从 WebView 的 cookie 存储里读取 SESSDATA，
// 存进钥匙串；不提供手动粘贴 cookie 的入口。
import SwiftUI
import WebKit

final class BilibiliWebController: ObservableObject {
    weak var webView: WKWebView?

    func captureCookies(completion: @escaping ([HTTPCookie]) -> Void) {
        guard let webView else {
            completion([])
            return
        }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies(completion)
    }
}

struct BilibiliLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var auth = BilibiliAuthStore.shared
    @StateObject private var controller = BilibiliWebController()
    @State private var isCapturing = false
    @State private var alertText: String?

    var body: some View {
        NavigationStack {
            BilibiliWebView(controller: controller) { cookies in
                handleCookies(cookies)
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("登录 B 站")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { capture() }
                        .disabled(isCapturing)
                }
            }
            .overlay {
                if isCapturing {
                    ProgressView()
                        .padding(18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .alert("还没登录成功", isPresented: Binding(
                get: { alertText != nil },
                set: { if !$0 { alertText = nil } }
            )) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(alertText ?? "")
            }
        }
    }

    private func capture() {
        isCapturing = true
        controller.captureCookies { cookies in
            Task { @MainActor in
                guard cookies.contains(where: { $0.name == "SESSDATA" }) else {
                    isCapturing = false
                    alertText = "还没检测到登录，请先在页面里完成登录"
                    return
                }
                auth.save(cookies: cookies)
                await auth.refreshAccount()
                isCapturing = false
                if auth.account != nil {
                    dismiss()
                } else {
                    alertText = auth.lastError ?? "登录状态校验失败，请重试"
                }
            }
        }
    }

    private func handleCookies(_ cookies: [HTTPCookie]) {
        guard cookies.contains(where: { $0.name == "SESSDATA" }) else { return }
        auth.save(cookies: cookies)
        Task {
            await auth.refreshAccount()
            if auth.account != nil { dismiss() }
        }
    }
}

private struct BilibiliWebView: UIViewRepresentable {
    let controller: BilibiliWebController
    let onCookies: ([HTTPCookie]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCookies: onCookies)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = BilibiliConfig().userAgent
        controller.webView = webView
        webView.load(URLRequest(url: BilibiliConfig().loginURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onCookies: ([HTTPCookie]) -> Void

        init(onCookies: @escaping ([HTTPCookie]) -> Void) {
            self.onCookies = onCookies
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [onCookies] cookies in
                guard cookies.contains(where: { $0.name == "SESSDATA" }) else { return }
                DispatchQueue.main.async { onCookies(cookies) }
            }
        }
    }
}
