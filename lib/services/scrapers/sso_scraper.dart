import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:html/parser.dart' as hp;
import '../../utils/network_error.dart';
import 'base_scraper.dart';

/// 處理學校 SSO 登入邏輯的類別
class SsoScraper extends BaseScraper {
  SsoScraper(super.dio);

  static const String _origin = 'https://webapp.yuntech.edu.tw';
  static const String loginPageUrl = '$_origin/YunTechSSO/Account/Login';
  static const String captchaUrl = '$_origin/YunTechSSO/Captcha/Number';

  /// 開啟二步驟驗證（TOTP / Google Authenticator）的帳號，登入後會被導向這頁。
  static const String authenticatorUrl =
      '$_origin/YunTechSSO/Account/Authenticator';

  /// TOTP 驗證碼的提交端點（Authenticator 表單的 action）。
  static const String validateTotpUrl =
      '$_origin/YunTechSSO/Account/ValidateGoogleAuthCode';

  /// 正規化學校回傳的轉址網址：補上 origin，並將同網域的 `http://` 升級為 `https://`，
  /// 避免 Azure App Gateway 偶發回傳 http 導致 `Secure` cookie 遺失。
  static String _normalizeRedirectUrl(String location) {
    if (location.startsWith('http://webapp.yuntech.edu.tw')) {
      return 'https://${location.substring('http://'.length)}';
    }
    if (location.startsWith('http')) {
      return location;
    }
    return '$_origin${location.startsWith('/') ? '' : '/'}$location';
  }

  /// 從登入／驗證頁 HTML 解析學校回傳的錯誤訊息。
  ///
  /// 支援新版 ASP.NET Core 的 `toastr.error(...)` / `toastr.warning(...)`
  /// （包含 JS 字串跳脫與雙重 HTML entity 編碼），以及舊版 MVC 的
  /// `.validation-summary-errors` / `.field-validation-error`。
  @visibleForTesting
  static String? extractServerError(String html) {
    final toastrPattern = RegExp(
      r'''toastr\.(?:error|warning)\(\s*("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')\s*[,)]''',
    );
    final match = toastrPattern.firstMatch(html);
    if (match != null) {
      final literal = match.group(1);
      if (literal != null) {
        final decodedJs = _decodeJsStringLiteral(literal);
        if (decodedJs != null) {
          final plain = hp.parseFragment(decodedJs).text?.trim() ?? '';
          if (plain.isNotEmpty) {
            return plain;
          }
        }
      }
    }

    final document = hp.parse(html);
    String? serverMessage;
    final validationSum = document
        .querySelector('.validation-summary-errors')
        ?.text
        .trim();
    if (validationSum != null && validationSum.isNotEmpty) {
      serverMessage = validationSum;
    }

    final fieldError = document
        .querySelector('.field-validation-error')
        ?.text
        .trim();
    if (fieldError != null && fieldError.isNotEmpty) {
      serverMessage = serverMessage == null
          ? fieldError
          : '$serverMessage ($fieldError)';
    }

    return serverMessage;
  }

  static String? _decodeJsStringLiteral(String literal) {
    try {
      if (literal.startsWith('"')) {
        final decoded = jsonDecode(literal);
        return decoded is String ? decoded : null;
      }
      if (literal.startsWith("'")) {
        final inner = literal
            .substring(1, literal.length - 1)
            .replaceAll(r"\'", "'")
            .replaceAll('"', r'\"');
        final decoded = jsonDecode('"$inner"');
        return decoded is String ? decoded : null;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// 初始化登入：獲取 VerificationToken 與驗證碼圖片
  Future<Map<String, dynamic>> loginInit() async {
    try {
      if (kDebugMode)
        print('SsoScraper: Fetching login page from $loginPageUrl');
      final response = await dio.get(
        loginPageUrl,
        options: Options(
          headers: {
            ...commonHeaders,
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8',
            'Upgrade-Insecure-Requests': '1',
            'Cache-Control': 'max-age=0',
          },
        ),
      );

      final document = parseHtml(response.data);

      final tokenElement = document.querySelector(
        'input[name="__RequestVerificationToken"]',
      );
      final token = getAttribute(tokenElement, 'value');

      if (token.isEmpty) {
        throw Exception('無法獲取登入驗證碼 (Token not found)');
      }

      if (kDebugMode) print('SsoScraper: Fetching captcha image...');
      final captchaRes = await dio.get(
        captchaUrl,
        options: Options(
          headers: {...commonHeaders, 'Referer': loginPageUrl},
          responseType: ResponseType.bytes,
        ),
      );

      final contentType = captchaRes.headers.value('content-type') ?? '';
      String base64Image = '';

      if (contentType.contains('image/')) {
        base64Image = base64Encode(captchaRes.data);
      } else {
        base64Image = utf8.decode(captchaRes.data);
      }

      return {
        'success': true,
        'verificationToken': token,
        'captchaImage': 'data:image/png;base64,$base64Image',
      };
    } catch (e) {
      if (kDebugMode) print('SsoScraper Error: $e');
      // 先判離線再歸類其他錯誤；message 僅供除錯 log，不進 UI。
      if (isNetworkError(e)) {
        return {
          'success': false,
          'status': 'network_error',
          'message': 'Network error during login init: $e',
        };
      }
      return {
        'success': false,
        'status': 'error',
        'message': 'Login init failed: $e',
      };
    }
  }

  /// 執行登入
  Future<Map<String, dynamic>> login({
    required String username,
    required String password,
    required String captcha,
    required String verificationToken,
    bool rememberMe = true,
  }) async {
    try {
      final formData = {
        '__RequestVerificationToken': verificationToken,
        'pLoginName': username,
        'pLoginPassword': password,
        'pSecretString': captcha.toUpperCase(),
        'pRememberMe': rememberMe.toString(),
        'RedirectTo': '',
        'auth_appid': '',
        'auth_token': '',
        'auth_sig': '',
        'auth_ts': '',
        'auth_nonce': '',
        'auth_version': '',
      };

      final response = await dio.post(
        loginPageUrl,
        data: formData,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            ...commonHeaders,
            'Referer': loginPageUrl,
            'Origin': _origin,
          },
          followRedirects: false,
          validateStatus: (status) => status! < 500,
        ),
      );

      if (response.statusCode == 302 || response.statusCode == 301) {
        final location = response.headers.value('location');
        if (kDebugMode) print('SsoScraper: Login redirecting to $location');

        // 新版 ASP.NET Core 在 Antiforgery 驗證失敗時會 302 導回登入頁，
        // 不能誤判成登入成功。
        if (location != null &&
            location.toLowerCase().contains('account/login')) {
          return {
            'success': false,
            'status': 'error',
            'message': 'Login redirected back to login page',
          };
        }

        // 開啟二步驟驗證（TOTP）的帳號：帳密／驗證碼正確後不會直接完成登入，
        // 而是被導向 Authenticator 頁要求輸入 6 碼驗證碼。抓該頁的新
        // __RequestVerificationToken 交給上層，讓 UI 收集 TOTP 後再提交。
        if (location != null && location.contains('Account/Authenticator')) {
          return await _fetchTotpChallenge(location);
        }

        if (location != null) {
          final redirectUrl = _normalizeRedirectUrl(location);

          await dio.get(
            redirectUrl,
            options: Options(headers: commonHeaders, followRedirects: true),
          );
        }

        return {'success': true, 'message': '登入成功'};
      }

      // 從頁面解析學校的驗證錯誤原文（帳密錯誤、驗證碼錯誤、帳號鎖定等）。
      // 有解析到才視為「憑證被明確拒絕」；200 但無驗證訊息代表頁面異常
      // （學校改版/服務異常），歸類為 error 而非帳密錯誤，避免誤導使用者。
      final serverMessage = extractServerError(response.data?.toString() ?? '');
      if (kDebugMode) {
        print(
          'SsoScraper: Login status=${response.statusCode}, '
          'serverMessage=$serverMessage',
        );
      }

      if (serverMessage != null) {
        return {
          'success': false,
          'status': 'rejected',
          'serverMessage': serverMessage,
          'message': serverMessage,
        };
      }
      return {
        'success': false,
        'status': 'error',
        'message': 'Login failed with no validation message (unexpected page)',
      };
    } catch (e) {
      if (isNetworkError(e)) {
        return {
          'success': false,
          'status': 'network_error',
          'message': 'Network error during login: $e',
        };
      }
      return {
        'success': false,
        'status': 'error',
        'message': 'Login request failed: $e',
      };
    }
  }

  /// 抓 Authenticator（TOTP）頁面並取出新的 __RequestVerificationToken。
  /// 回傳 `mfaRequired: true`，讓上層改為收集 6 碼驗證碼再呼叫 [submitTotp]。
  Future<Map<String, dynamic>> _fetchTotpChallenge(String location) async {
    final url = _normalizeRedirectUrl(location);
    final res = await dio.get(
      url,
      options: Options(
        headers: {...commonHeaders, 'Referer': loginPageUrl},
        followRedirects: true,
      ),
    );

    final document = parseHtml(res.data);
    final tokenElement = document.querySelector(
      'input[name="__RequestVerificationToken"]',
    );
    final token = getAttribute(tokenElement, 'value');

    if (token.isEmpty) {
      // 拿不到 token 就無法提交 TOTP；回報錯誤讓使用者重登。
      return {'success': false, 'status': 'error', 'message': '無法取得二步驟驗證表單'};
    }

    return {'success': false, 'mfaRequired': true, 'verificationToken': token};
  }

  /// 提交 TOTP（Google Authenticator）6 碼驗證碼。
  ///
  /// [verificationToken] 是 [_fetchTotpChallenge] 從 Authenticator 頁取得的
  /// 新 token。驗證碼正確 → 302 完成登入；錯誤 → 學校會把使用者踢回登入頁
  /// （整個 session 作廢），此時回傳 `success: false` 並附 `restart: true`，
  /// 由上層引導重新登入（含重新取得驗證碼）。
  Future<Map<String, dynamic>> submitTotp({
    required String code,
    required String verificationToken,
  }) async {
    try {
      final formData = {
        '__RequestVerificationToken': verificationToken,
        'ValidateCode': code.trim(),
        // Authenticator 表單的隱藏欄位（外部驗證整合用，正常流程皆為空）。
        'auth_appid': '',
        'auth_token': '',
        'auth_sig': '',
        'auth_ts': '',
        'auth_nonce': '',
        'auth_version': '',
        'UrlQuery': '',
      };

      final response = await dio.post(
        validateTotpUrl,
        data: formData,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          headers: {
            ...commonHeaders,
            'Referer': authenticatorUrl,
            'Origin': _origin,
          },
          followRedirects: false,
          validateStatus: (status) => status! < 500,
        ),
      );

      if (response.statusCode == 302 || response.statusCode == 301) {
        final location = response.headers.value('location') ?? '';
        if (kDebugMode) print('SsoScraper: TOTP redirecting to $location');

        // 驗證碼錯誤 → 被導回登入頁，session 已失效，需重新登入。
        if (location.toLowerCase().contains('account/login')) {
          return {
            'success': false,
            'status': 'rejected',
            'restart': true,
            'message': '二步驟驗證碼錯誤',
          };
        }

        final redirectUrl = _normalizeRedirectUrl(location);
        await dio.get(
          redirectUrl,
          options: Options(headers: commonHeaders, followRedirects: true),
        );
        return {'success': true, 'message': '登入成功'};
      }

      // 沒有轉址（停留在 Authenticator 頁）視為驗證失敗，可再試一次。
      final serverMessage = extractServerError(response.data?.toString() ?? '');
      return {
        'success': false,
        'status': 'rejected',
        'message': (serverMessage != null && serverMessage.isNotEmpty)
            ? serverMessage
            : '二步驟驗證碼錯誤',
      };
    } catch (e) {
      if (isNetworkError(e)) {
        return {
          'success': false,
          'status': 'network_error',
          'message': 'Network error during TOTP validation: $e',
        };
      }
      return {
        'success': false,
        'status': 'error',
        'message': 'TOTP validation request failed: $e',
      };
    }
  }
}
