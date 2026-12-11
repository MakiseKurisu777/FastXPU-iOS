import SwiftUI
import WebKit
import UIKit

/// 官方 H5（uni-app）的日志采集。
///
/// 官方页是别人的代码，出问题时光看原生侧日志什么都看不到。这里做三件事：
///  1. 抓 H5 自己 console 打的内容
///  2. 注入 hook，拦 `uni.request`（url / statusCode / 响应前 400 字节）、
///     `uni.showModal` / `uni.showToast`（弹窗文案）、带 token 的 storage 读写，
///     并兜底拦 `XMLHttpRequest`
///  3. H5 侧通过 `window.webkit.messageHandlers.xpuLog` 把内容回传给 LogStore.js
///
/// hook 幂等：每个目标单独打标记（`__xpu`），可重复注入。
enum WebLog {

    static let hook = """
(function(){
  if (window.__xpuHook) { window.__xpuHook(); return; }
  function post(t, d) {
    try {
      var h = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.xpuLog;
      if (h) { h.postMessage(JSON.stringify({t: t, d: d})); }
    } catch (e) {}
  }
  ['log','info','warn','error'].forEach(function (n) {
    var o = console[n];
    if (!o || o.__xpu) { return; }
    var w = function () {
      var s = Array.prototype.slice.call(arguments).map(function (x) {
        try { return typeof x === 'string' ? x : JSON.stringify(x); } catch (e) { return String(x); }
      }).join(' ').slice(0, 400);
      post('console.' + n, {m: s});
      return o.apply(console, arguments);
    };
    w.__xpu = true;
    console[n] = w;
  });
  function patchUni() {
    var uni = window.uni;
    if (!uni) { return; }
    if (uni.request && !uni.request.__xpu) {
      var orig = uni.request;
      var wrapped = function (opt) {
        opt = opt || {};
        var url = opt.url || '';
        var method = opt.method || 'GET';
        post('req.send', {u: url, m: method, b: opt.data ? JSON.stringify(opt.data).slice(0, 300) : ''});
        var s = opt.success, f = opt.fail, c = opt.complete;
        opt.success = function (r) {
          post('req.ok', {u: url, s: r && r.statusCode, d: r && r.data ? JSON.stringify(r.data).slice(0, 400) : ''});
          return s && s.apply(this, arguments);
        };
        opt.fail = function (e) {
          post('req.fail', {u: url, e: JSON.stringify(e || {}).slice(0, 300)});
          return f && f.apply(this, arguments);
        };
        opt.complete = function (r) {
          post('req.done', {u: url, s: r && r.statusCode});
          return c && c.apply(this, arguments);
        };
        return orig.call(this, opt);
      };
      wrapped.__xpu = true;
      uni.request = wrapped;
    }
    ['showModal', 'showToast'].forEach(function (name) {
      if (uni[name] && !uni[name].__xpu) {
        var o2 = uni[name];
        var w2 = function (o) {
          post('ui.' + name, {title: (o && o.title) || '', content: (o && o.content) || ''});
          return o2.apply(this, arguments);
        };
        w2.__xpu = true;
        uni[name] = w2;
      }
    });
  }
  function patchXhr() {
    var P = window.XMLHttpRequest && XMLHttpRequest.prototype;
    if (!P || P.__xpu) { return; }
    P.__xpu = true;
    var open = P.open, send = P.send;
    P.open = function (m, u) {
      this.__xpuUrl = String(u || '');
      this.__xpuMethod = String(m || '');
      return open.apply(this, arguments);
    };
    P.send = function () {
      var self = this;
      this.addEventListener('loadend', function () {
        var body = '';
        try { body = String(self.responseText || '').slice(0, 400); } catch (e) {}
        post('xhr', {u: self.__xpuUrl, m: self.__xpuMethod, s: self.status, d: body});
      });
      return send.apply(this, arguments);
    };
  }
  function patchStorage() {
    var P = window.Storage && Storage.prototype;
    if (!P || P.__xpu) { return; }
    P.__xpu = true;
    ['getItem', 'setItem', 'removeItem'].forEach(function (n) {
      var o3 = P[n];
      P[n] = function (k) {
        var v = o3.apply(this, arguments);
        if (String(k).toLowerCase().indexOf('token') >= 0) {
          var val = n === 'getItem' ? v : (arguments[1] || '');
          post('storage.' + n, {k: String(k), v: String(val).slice(0, 80)});
        }
        return v;
      };
    });
  }
  window.__xpuHook = function () {
    try { patchUni(); patchXhr(); patchStorage(); } catch (e) { post('hook.err', {e: String(e)}); }
  };
  // uni 常在注入之后才被赋值，用 setter 在它出现的瞬间就挂上
  try {
    var _uni = window.uni;
    if (!_uni || !_uni.request || !_uni.request.__xpu) {
      Object.defineProperty(window, 'uni', {
        configurable: true,
        get: function () { return _uni; },
        set: function (v) { _uni = v; try { patchUni(); } catch (e) {} }
      });
    }
  } catch (e) {}
  window.__xpuHook();
  var n = 0;
  var timer = setInterval(function () {
    n++;
    window.__xpuHook();
    if (n > 40) { clearInterval(timer); }
  }, 250);
})();
"""

    static func userScript() -> WKUserScript {
        WKUserScript(source: hook, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }
}

private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(ucc, didReceive: message)
    }
}

/// 官方 H5 容器：注入 SSO cookie、可选 Referer、抓 H5 日志、拉起外部支付 App
struct WebViewContainer: UIViewRepresentable {
    let url: URL
    var referer: String? = nil
    var cookies: [(name: String, value: String)] = []
    var jwt: String = ""
    let tag: String
    /// 改这个值就重新加载当前页
    var reloadToken: Int = 0
    var onStart: (String) -> Void = { _ in }
    var onFinish: (String) -> Void = { _ in }
    var studentCookies: [Cookie]? = nil
    var onFailure: ((String) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        if studentCookies != nil {
            cfg.websiteDataStore = .nonPersistent()
        } else {
            cfg.userContentController.addUserScript(WebLog.userScript())
            cfg.userContentController.add(WeakScriptHandler(context.coordinator), name: "xpuLog")
        }
        cfg.allowsInlineMediaPlayback = true
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = Const.ua
        wv.navigationDelegate = context.coordinator
        wv.allowsBackForwardNavigationGestures = true

        if let studentCookies, let host = url.host {
            let store = cfg.websiteDataStore.httpCookieStore
            var request = URLRequest(url: url)
            if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
            Task { @MainActor [weak wv] in
                for cookie in studentCookies {
                    guard cookie.domain == host || (!cookie.hostOnly && host.hasSuffix("." + cookie.domain)),
                          cookie.expires.map({ $0 > Date() }) ?? true else { continue }
                    var properties: [HTTPCookiePropertyKey: Any] = [
                        .name: cookie.name, .value: cookie.value, .domain: host,
                        .path: cookie.path, .secure: "TRUE",
                    ]
                    if let expires = cookie.expires { properties[.expires] = expires }
                    if let cookie = HTTPCookie(properties: properties) { await store.setCookie(cookie) }
                }
                wv?.load(request)
            }
            return wv
        }

        // SSO 的 cookie 注入门户与一卡通两个域
        let store = WKWebsiteDataStore.default().httpCookieStore
        for host in ["sz.xpu.edu.cn", "yktyd.xpu.edu.cn"] {
            for c in cookies {
                if let ck = HTTPCookie(properties: [
                    .name: c.name, .value: c.value, .domain: host, .path: "/",
                    .secure: "TRUE", .expires: Date().addingTimeInterval(86400),
                ]) {
                    store.setCookie(ck)
                }
            }
        }
        // 页面里若带了 cloud-water（浴室）模块，它只认 cookie 里的 jwt
        if !jwt.isEmpty {
            if let ck = HTTPCookie(properties: [
                .name: "jwt", .value: jwt, .domain: "yktyd.xpu.edu.cn", .path: "/user/",
                .secure: "TRUE", .expires: Date().addingTimeInterval(86400),
            ]) {
                store.setCookie(ck)
            }
        }
        LogStore.web("\(tag) 注入 cookie \(cookies.count) 个 + jwt(\(jwt.count))，入口 \(url.absoluteString)")

        var req = URLRequest(url: url)
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
        wv.load(req)
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.token != reloadToken {
            context.coordinator.token = reloadToken
            uiView.reload()
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: WebViewContainer
        var token: Int
        init(_ p: WebViewContainer) { parent = p; token = p.reloadToken }

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            LogStore.js(parent.tag, message.body as? String ?? "")
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            let u = webView.url?.absoluteString ?? ""
            if parent.studentCookies == nil { LogStore.web("\(parent.tag) 开始加载 \(u)") }
            parent.onStart(u)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let u = webView.url?.absoluteString ?? ""
            if parent.studentCookies == nil {
                webView.evaluateJavaScript(WebLog.hook)
                LogStore.web("\(parent.tag) 加载完成 \(u)")
            }
            parent.onFinish(u)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            fail(webView, error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            fail(webView, error)
        }

        private func fail(_ webView: WKWebView, _ error: Error) {
            if let onFailure = parent.onFailure {
                if (error as NSError).code != NSURLErrorCancelled { onFailure(error.localizedDescription) }
                return
            }
            let u = webView.url?.absoluteString ?? ""
            LogStore.e("\(parent.tag) 主文档加载失败 \(u) \(error.localizedDescription)")
            parent.onFinish(u)
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let u = action.request.url?.absoluteString ?? ""
            if parent.studentCookies != nil {
                let scheme = action.request.url?.scheme
                decisionHandler(scheme == "https" || scheme == "about" ? .allow : .cancel)
                return
            }
            for p in ["alipays:", "weixin:", "wxpay:", "intent:"] where u.hasPrefix(p) {
                LogStore.web("\(parent.tag) 拉起外部应用 \(u)")
                if let url = action.request.url { UIApplication.shared.open(url) }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if parent.studentCookies != nil, response.isForMainFrame,
               let code = (response.response as? HTTPURLResponse)?.statusCode, code >= 400 {
                parent.onFailure?("学校页面暂时无法打开（HTTP \(code)）")
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}
