package com.washatv.player

import android.content.Context
import android.graphics.Color
import android.os.Message
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout

/** WebView settings tuned for PHP gateways and Google reCAPTCHA challenges. */
object GatewayWebViewHelper {

    /** Chrome-like UA without the WebView `; wv` token — reCAPTCHA often blocks WebView UAs. */
    fun browserUserAgent(context: Context): String {
        val default = WebSettings.getDefaultUserAgent(context)
        return when {
            default.contains("; wv") -> default.replace("; wv", "")
            default.contains(" wv ") -> default.replace(" wv ", " ")
            else -> default
        }
    }

    fun applySettings(webView: WebView, context: Context, userAgent: String? = null) {
        webView.setBackgroundColor(Color.BLACK)
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            databaseEnabled = true
            allowFileAccess = true
            allowContentAccess = true
            allowFileAccessFromFileURLs = true
            allowUniversalAccessFromFileURLs = true
            mediaPlaybackRequiresUserGesture = false
            mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
            setSupportMultipleWindows(true)
            javaScriptCanOpenWindowsAutomatically = true
            loadWithOverviewMode = true
            useWideViewPort = true
            loadsImagesAutomatically = true
            blockNetworkImage = false
            cacheMode = WebSettings.LOAD_DEFAULT
            setSupportZoom(true)
            builtInZoomControls = false
            displayZoomControls = false
            userAgentString = userAgent?.takeIf { it.isNotBlank() } ?: browserUserAgent(context)
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(webView, true)
    }

    /**
     * Handles reCAPTCHA popups (`window.open`) by hosting a child WebView over the player container.
     */
    fun createChromeClient(
        hostWebView: WebView,
        onConsoleMessage: ((android.webkit.ConsoleMessage?) -> Unit)? = null,
    ): WebChromeClient {
        return object : WebChromeClient() {
            override fun onCreateWindow(
                view: WebView,
                isDialog: Boolean,
                isUserGesture: Boolean,
                resultMsg: Message,
            ): Boolean {
                val popup = WebView(view.context)
                applySettings(popup, view.context, view.settings.userAgentString)
                popup.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(
                        w: WebView,
                        request: android.webkit.WebResourceRequest,
                    ): Boolean = false
                }
                popup.webChromeClient = object : WebChromeClient() {
                    override fun onCloseWindow(window: WebView) {
                        dismissPopup(window)
                    }
                }
                val parent = view.parent as? ViewGroup
                    ?: (hostWebView.parent as? ViewGroup)
                    ?: return false
                parent.addView(
                    popup,
                    FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    ),
                )
                val transport = resultMsg.obj as? WebView.WebViewTransport ?: return false
                transport.webView = popup
                resultMsg.sendToTarget()
                return true
            }

            override fun onCloseWindow(window: WebView) {
                dismissPopup(window)
            }

            override fun onPermissionRequest(request: android.webkit.PermissionRequest?) {
                request?.grant(request.resources)
            }

            override fun onConsoleMessage(
                consoleMessage: android.webkit.ConsoleMessage?,
            ): Boolean {
                onConsoleMessage?.invoke(consoleMessage)
                return true
            }
        }
    }

    private fun dismissPopup(window: WebView) {
        (window.parent as? ViewGroup)?.removeView(window)
        window.stopLoading()
        window.destroy()
    }

    /**
     * WebView EME compat for embed pages that ship their own Shaka.
     * PlayReady/FairPlay are remapped to Widevine L3. ClearKey is left unchanged:
     * adding robustness or calling player.configure() inside load() makes Shaka
     * abort with error 6001 (LOAD_INTERRUPTED).
     */
    const val EME_L3_COMPAT_JS = """
        (function(){
          var WV = 'com.widevine.alpha';
          var L3 = 'SW_SECURE_CRYPTO';
          function isPlayReady(ks) {
            return String(ks || '').toLowerCase().indexOf('playready') >= 0;
          }
          function isFairPlay(ks) {
            var s = String(ks || '').toLowerCase();
            return s.indexOf('fairplay') >= 0 || s.indexOf('com.apple.fps') >= 0;
          }
          function mapKeySystem(ks) {
            if (isPlayReady(ks) || isFairPlay(ks)) return WV;
            return ks;
          }
          function isClearKey(ks) {
            var s = String(ks || '').toLowerCase();
            return s.indexOf('clearkey') >= 0 || s.indexOf('clear-key') >= 0 || s.indexOf('clear_key') >= 0;
          }
          function softenCap(cap, keySystem) {
            if (!cap || typeof cap !== 'object') return cap;
            var c = {};
            for (var k in cap) {
              if (Object.prototype.hasOwnProperty.call(cap, k) && k !== 'encryptionScheme') c[k] = cap[k];
            }
            if (isClearKey(keySystem)) {
              c.robustness = '';
              return c;
            }
            var r = String(c.robustness || '');
            if (!r || r.indexOf('HW_') === 0 || r.indexOf('SW_SECURE_DECODE') === 0) {
              c.robustness = L3;
            }
            return c;
          }
          function softenConfig(cfg) {
            if (!cfg || typeof cfg !== 'object') return cfg;
            var c = {};
            for (var k in cfg) if (Object.prototype.hasOwnProperty.call(cfg, k)) c[k] = cfg[k];
            if (c.videoCapabilities) c.videoCapabilities = [].map.call(c.videoCapabilities, softenCap);
            if (c.audioCapabilities) c.audioCapabilities = [].map.call(c.audioCapabilities, softenCap);
            if (c.persistentState === 'required') c.persistentState = 'optional';
            if (c.distinctiveIdentifier === 'required') c.distinctiveIdentifier = 'optional';
            if (c.sessionTypes && c.sessionTypes.length && c.sessionTypes.indexOf('temporary') < 0) {
              c.sessionTypes = ['temporary'];
            }
            return c;
          }
          function softenMcKeySystemConfig(ksc) {
            if (!ksc || typeof ksc !== 'object') return ksc;
            var c = {};
            for (var k in ksc) if (Object.prototype.hasOwnProperty.call(ksc, k)) c[k] = ksc[k];
            c.keySystem = mapKeySystem(c.keySystem || WV);
            if (isClearKey(c.keySystem)) {
              if (c.video) c.video = softenCap(c.video, c.keySystem);
              if (c.audio) c.audio = softenCap(c.audio, c.keySystem);
              return c;
            }
            if (c.video) {
              c.video = softenCap(c.video);
              if (c.video && 'encryptionScheme' in c.video) delete c.video.encryptionScheme;
            }
            if (c.audio) {
              c.audio = softenCap(c.audio);
              if (c.audio && 'encryptionScheme' in c.audio) delete c.audio.encryptionScheme;
            }
            if (!c.video && !c.audio) {
              c.video = { contentType: 'video/mp4; codecs="avc1.42E01E"', robustness: L3 };
              c.audio = { contentType: 'audio/mp4; codecs="mp4a.40.2"', robustness: L3 };
            }
            if (c.persistentState === 'required') c.persistentState = 'optional';
            if (c.distinctiveIdentifier === 'required') c.distinctiveIdentifier = 'optional';
            return c;
          }
          function l3FallbackConfigs() {
            return [{
              initDataTypes: ['cenc', 'keyids', 'webm'],
              distinctiveIdentifier: 'optional',
              persistentState: 'optional',
              sessionTypes: ['temporary'],
              videoCapabilities: [
                {contentType: 'video/mp4; codecs="avc1.42E01E"', robustness: L3},
                {contentType: 'video/mp4; codecs="avc1.4d401e"', robustness: L3},
                {contentType: 'video/mp4; codecs="avc1.64001e"', robustness: L3},
                {contentType: 'video/mp4; codecs="avc1.64001f"', robustness: L3},
                {contentType: 'video/mp4; codecs="avc1.640028"', robustness: L3}
              ],
              audioCapabilities: [
                {contentType: 'audio/mp4; codecs="mp4a.40.2"', robustness: L3}
              ]
            }];
          }
          function installEmeWrap() {
            var cur = navigator.requestMediaKeySystemAccess;
            if (!cur || cur.__washaWrapped) return;
            var orig = cur.bind(navigator);
            var wrapped = function(keySystem, configs) {
              var mapped = mapKeySystem(keySystem);
              if (mapped !== keySystem) {
                console.info('WashaEme: remap ' + keySystem + ' → ' + mapped);
              }
              if (isClearKey(mapped) || isClearKey(keySystem)) {
                var ck = configs;
                try {
                  ck = [].map.call(configs || [], function(cfg) {
                    var c = softenConfig(cfg);
                    if (c.videoCapabilities) {
                      c.videoCapabilities = [].map.call(c.videoCapabilities, function(cap) {
                        return softenCap(cap, mapped);
                      });
                    }
                    if (c.audioCapabilities) {
                      c.audioCapabilities = [].map.call(c.audioCapabilities, function(cap) {
                        return softenCap(cap, mapped);
                      });
                    }
                    return c;
                  });
                } catch (eCk) {}
                console.info('WashaEme: request ' + mapped);
                return orig(mapped, ck && ck.length ? ck : configs);
              }
              var next = configs;
              try { next = [].map.call(configs || [], softenConfig); } catch (e) {}
              if (!next || !next.length) next = l3FallbackConfigs();
              console.info('WashaEme: request ' + mapped);
              return orig(mapped, next).catch(function(err) {
                console.info('WashaEme: retry L3 after ' + (err && err.name));
                return orig(WV, l3FallbackConfigs());
              });
            };
            wrapped.__washaWrapped = true;
            navigator.requestMediaKeySystemAccess = wrapped;
          }
          function installMcWrap() {
            try {
              if (!navigator.mediaCapabilities || !navigator.mediaCapabilities.decodingInfo) return;
              var mc = navigator.mediaCapabilities;
              if (mc.decodingInfo.__washaWrapped) return;
              var origDi = mc.decodingInfo.bind(mc);
              var wrappedDi = function(config) {
                var cfg = config;
                try {
                  if (config && typeof config === 'object') {
                    cfg = {};
                    for (var k in config) if (Object.prototype.hasOwnProperty.call(config, k)) cfg[k] = config[k];
                    if (cfg.keySystemConfiguration) {
                      cfg.keySystemConfiguration = softenMcKeySystemConfig(cfg.keySystemConfiguration);
                      console.info('WashaEme: mc ' + cfg.keySystemConfiguration.keySystem);
                    }
                  }
                } catch (e) {}
                return origDi(cfg).then(function(result) {
                  try {
                    if (result && result.supported === false && cfg && cfg.keySystemConfiguration &&
                        !isClearKey(cfg.keySystemConfiguration.keySystem)) {
                      var retry = {};
                      for (var k2 in cfg) if (Object.prototype.hasOwnProperty.call(cfg, k2)) retry[k2] = cfg[k2];
                      retry.keySystemConfiguration = softenMcKeySystemConfig({
                        keySystem: WV,
                        initDataType: (cfg.keySystemConfiguration && cfg.keySystemConfiguration.initDataType) || 'cenc',
                        video: { contentType: 'video/mp4; codecs="avc1.42E01E"', robustness: L3 },
                        audio: { contentType: 'audio/mp4; codecs="mp4a.40.2"', robustness: L3 },
                        distinctiveIdentifier: 'optional',
                        persistentState: 'optional',
                        sessionType: 'temporary'
                      });
                      console.info('WashaEme: mc retry L3');
                      return origDi(retry);
                    }
                  } catch (e2) {}
                  return result;
                });
              };
              wrappedDi.__washaWrapped = true;
              mc.decodingInfo = wrappedDi;
            } catch (e) {}
          }
          function hookShaka() {
            installEmeWrap();
            installMcWrap();
            return true;
          }
          installEmeWrap();
          installMcWrap();
          hookShaka();
          if (!window.__washaEmeTimer) {
            var tries = 0;
            window.__washaEmeTimer = setInterval(function() {
              tries++;
              installEmeWrap();
              installMcWrap();
              hookShaka();
              if (tries > 60) {
                clearInterval(window.__washaEmeTimer);
                window.__washaEmeTimer = null;
              }
            }, 200);
          }
        })();
    """
    /** Returns `video` when a player element exists, `captcha` while reCAPTCHA is on screen. */
    const val PAGE_PROBE_JS = """
        (function(){
          try{
            if(document.querySelector('video')) return 'video';
            if(document.querySelector('iframe[src*="recaptcha"], iframe[src*="google.com/recaptcha"], .g-recaptcha, [data-sitekey]')) return 'captcha';
          }catch(e){}
          return 'waiting';
        })();
    """
}
