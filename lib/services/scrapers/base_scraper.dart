import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:html/parser.dart' as hp;
import 'package:html/dom.dart' as dom;

/// 所有學校資料爬取類的基底
abstract class BaseScraper {
  final Dio dio;

  BaseScraper(this.dio);

  /// 將 HTML 字串轉換為可操作的 Document 物件
  dom.Document parseHtml(dynamic html) {
    if (html is String) return hp.parse(html);
    return hp.parse(html.toString());
  }

  /// 解析相對或同網域 `http://` 轉址網址，確保繼續以 HTTPS 傳送 Secure cookie。
  static String _resolveRedirectUrl(String currentUrl, String nextUrl) {
    if (nextUrl.startsWith('http://webapp.yuntech.edu.tw')) {
      return 'https://${nextUrl.substring('http://'.length)}';
    }
    if (nextUrl.startsWith('http')) {
      return nextUrl;
    }
    final uri = Uri.parse(currentUrl);
    return '${uri.scheme}://${uri.host}${nextUrl.startsWith('/') ? '' : '/'}$nextUrl';
  }

  /// 從「頁面重新導向中」HTML 解析 `var|let|const redirectUrl = "..."` 或 `'...'` 的目標網址。
  ///
  /// 新版 ASP.NET Core 改用雙引號且會將 `&` 編碼為 `\u0026`，透過 JSON 解碼還原。
  @visibleForTesting
  static String? extractJsRedirectUrl(String html) {
    final pattern = RegExp(
      r'''(?:var|let|const)\s+redirectUrl\s*=\s*("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')''',
    );
    final match = pattern.firstMatch(html);
    if (match == null) return null;

    final literal = match.group(1);
    if (literal == null) return null;

    String? decoded;
    try {
      if (literal.startsWith('"')) {
        final value = jsonDecode(literal);
        decoded = value is String ? value : null;
      } else if (literal.startsWith("'")) {
        final inner = literal
            .substring(1, literal.length - 1)
            .replaceAll(r"\'", "'")
            .replaceAll('"', r'\"');
        final value = jsonDecode('"$inner"');
        decoded = value is String ? value : null;
      }
    } catch (_) {
      return null;
    }

    final trimmed = decoded?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  /// 封裝 GET 請求，並處理雲科大特有的 JavaScript 導向 (Redirecting 頁面)
  Future<Response> getWithRedirects(String url, {Options? options}) async {
    String currentUrl = url;
    int redirectCount = 0;
    const int maxRedirects = 10;

    while (redirectCount < maxRedirects) {
      final response = await dio.get(
        currentUrl,
        options: (options ?? Options(headers: commonHeaders)).copyWith(
          followRedirects: false,
          validateStatus: (status) => status! < 500,
        ),
      );

      if (response.statusCode == 301 || response.statusCode == 302) {
        final nextUrl = response.headers.value('location');
        if (nextUrl != null) {
          final nextUri = _resolveRedirectUrl(currentUrl, nextUrl);

          if (kDebugMode) {
            print('BaseScraper: Detected HTTP 302 redirect to $nextUri');
          }
          currentUrl = nextUri;
          redirectCount++;
          continue;
        }
      }

      if (response.data is String) {
        final nextUrl = extractJsRedirectUrl(response.data as String);
        if (nextUrl != null) {
          final nextUri = _resolveRedirectUrl(currentUrl, nextUrl);

          if (kDebugMode) {
            print('BaseScraper: Detected JS redirect to $nextUri');
          }
          currentUrl = nextUri;
          redirectCount++;
          continue;
        }
      }

      return response;
    }
    throw Exception('Too many redirects');
  }

  /// 模擬瀏覽器的 User-Agent，確保不會被學校伺服器阻擋
  Map<String, String> get commonHeaders => {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36',
    'Accept':
        'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7',
    'Accept-Language': 'zh-TW,zh;q=0.9,en-US;q=0.8,en;q=0.7',
  };

  /// 輔助方法：安全地獲取元素文字
  String getText(dom.Element? element) {
    return element?.text.trim() ?? '';
  }

  /// 輔助方法：安全地獲取元素屬性
  String getAttribute(dom.Element? element, String attribute) {
    return element?.attributes[attribute]?.trim() ?? '';
  }
}
