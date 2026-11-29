import Foundation

/// The one channel from the page to Pocket: a user script, injected before
/// the page's own, replaces `window.Notification` and
/// `navigator.setAppBadge` and posts what the page would have shown as a
/// plain dictionary to a `WKScriptMessageHandler`. Nothing in the page's
/// DOM is read.
enum WebClientBridge {
    /// Name of the script message handler, `window.webkit.messageHandlers.<name>`.
    static let handlerName = "pocketWebClient"

    static let maxTitleLength = 120
    static let maxBodyLength = 400
    static let maxTagLength = 120

    /// A notification the page raised.
    struct Notification: Equatable, Sendable {
        var title: String
        var body: String
        var tag: String
    }

    /// Reads a message body as the script posts it. The page is third-party
    /// code, so everything is checked: anything but a notification with
    /// some text is dropped, and the text is capped.
    static func decode(_ message: Any) -> Notification? {
        guard let fields = message as? [String: Any], fields["kind"] as? String == "notification" else { return nil }
        guard let title = text(fields["title"]), let body = text(fields["body"]), let tag = text(fields["tag"]) else {
            return nil
        }
        guard !title.isEmpty || !body.isEmpty else { return nil }
        return Notification(
            title: String(title.prefix(maxTitleLength)),
            body: String(body.prefix(maxBodyLength)),
            tag: String(tag.prefix(maxTagLength))
        )
    }

    /// Reads an app badge the page set (Telegram's unread count). Nil for
    /// anything else; a badge without a number (a bare "something new"
    /// flag) is nil too, and clearing it is 0.
    static func decodeBadge(_ message: Any) -> Int? {
        guard let fields = message as? [String: Any], fields["kind"] as? String == "badge",
              let number = fields["count"] as? NSNumber
        else { return nil }
        let value = number.doubleValue
        guard value.isFinite, value >= 0, value < Double(Int32.max) else { return nil }
        return Int(value)
    }

    /// A missing field is empty text; a field of another type is invalid.
    private static func text(_ value: Any?) -> String? {
        guard let value else { return "" }
        guard let string = value as? String else { return nil }
        return string.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Injected at document start in the page's own world. Replaces
    /// `Notification` outright — WKWebView offers none of its own — and
    /// reports itself as permitted, so the page never asks again.
    static var notificationScript: String {
        source.replacingOccurrences(of: "HANDLER", with: handlerName)
    }

    private static let source = """
    (function () {
      'use strict';
      if (window.__pocketNotificationBridge) { return; }
      var text = function (value) { return value === undefined || value === null ? '' : String(value); };
      var announce = function (title, options) {
        options = options || {};
        try {
          window.webkit.messageHandlers.HANDLER.postMessage({
            kind: 'notification',
            title: text(title),
            body: text(options.body),
            tag: text(options.tag)
          });
        } catch (error) {}
      };

      function PocketNotification(title, options) {
        if (!(this instanceof PocketNotification)) {
          throw new TypeError("Failed to construct 'Notification': Please use the 'new' operator.");
        }
        options = options || {};
        this.title = text(title);
        this.body = text(options.body);
        this.tag = text(options.tag);
        this.icon = text(options.icon);
        this.data = options.data === undefined ? null : options.data;
        this.silent = !!options.silent;
        this.onclick = null;
        this.onclose = null;
        this.onerror = null;
        this.onshow = null;
        announce(title, options);
      }
      PocketNotification.prototype.close = function () {};
      PocketNotification.prototype.addEventListener = function () {};
      PocketNotification.prototype.removeEventListener = function () {};
      PocketNotification.prototype.dispatchEvent = function () { return true; };
      PocketNotification.requestPermission = function (callback) {
        if (typeof callback === 'function') { try { callback('granted'); } catch (error) {} }
        return Promise.resolve('granted');
      };
      Object.defineProperty(PocketNotification, 'permission', { get: function () { return 'granted'; } });
      Object.defineProperty(PocketNotification, 'maxActions', { get: function () { return 0; } });
      Object.defineProperty(window, 'Notification', { value: PocketNotification, writable: true, configurable: true });

      if (window.ServiceWorkerRegistration && window.ServiceWorkerRegistration.prototype) {
        window.ServiceWorkerRegistration.prototype.showNotification = function (title, options) {
          announce(title, options);
          return Promise.resolve();
        };
      }
      var badge = function (count) {
        try { window.webkit.messageHandlers.HANDLER.postMessage({ kind: 'badge', count: count }); } catch (error) {}
        return Promise.resolve();
      };
      try {
        Object.defineProperty(Navigator.prototype, 'setAppBadge', {
          value: function (count) { return count === undefined ? Promise.resolve() : badge(Number(count)); },
          writable: true, configurable: true
        });
        Object.defineProperty(Navigator.prototype, 'clearAppBadge', {
          value: function () { return badge(0); }, writable: true, configurable: true
        });
      } catch (error) {}
      Object.defineProperty(window, '__pocketNotificationBridge', { value: true });
    })();
    """
}
