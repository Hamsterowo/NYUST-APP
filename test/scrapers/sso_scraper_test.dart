import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yun_tool/services/scrapers/sso_scraper.dart';

import 'fake_adapter.dart';

ResponseBody _redirectBody(String location, {int status = 302}) =>
    ResponseBody.fromString(
      '',
      status,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        'location': [location],
      },
    );

void main() {
  group('SsoScraper.extractServerError', () {
    test('decodes ASP.NET Core toastr.error with escaped HTML entities', () {
      const html = r'''
        <script>
          $(function () {
            toastr.error(" \u0026#x932F;\u0026#x8AA4;\u0026#x7684;\u0026#x767B;\u0026#x5165;\u0026#x9A57;\u0026#x8B49;\u0026#x78BC; Invalid validation code.  ");
          });
        </script>
      ''';

      expect(
        SsoScraper.extractServerError(html),
        '錯誤的登入驗證碼 Invalid validation code.',
      );
    });

    test('handles single-quoted toastr.error and toastr.warning', () {
      const singleQuoted = "<script>toastr.error('帳號或密碼錯誤');</script>";
      const warning = '<script>toastr.warning("請注意密碼強度", "提示");</script>';

      expect(SsoScraper.extractServerError(singleQuoted), '帳號或密碼錯誤');
      expect(SsoScraper.extractServerError(warning), '請注意密碼強度');
    });

    test('falls back to legacy validation-summary and field-validation', () {
      const html = '''
        <div class="validation-summary-errors">登入失敗</div>
        <span class="field-validation-error">密碼錯誤</span>
      ''';

      expect(SsoScraper.extractServerError(html), '登入失敗 (密碼錯誤)');
    });

    test('returns null when no error markup exists', () {
      const html = '<html><body><form id="LoginForm"></form></body></html>';

      expect(SsoScraper.extractServerError(html), isNull);
    });
  });

  group('SsoScraper.login', () {
    test(
      'sends urlencoded form data, Origin/Referer, and auth_* fields',
      () async {
        final dio = Dio();
        final adapter = FakeHtmlAdapter((options) {
          if (options.method == 'POST') {
            return _redirectBody('/YunTechSSO/');
          }
          return htmlBody('<html><body>OK</body></html>');
        });
        dio.httpClientAdapter = adapter;

        final result = await SsoScraper(dio).login(
          username: 'B11217990',
          password: 'My@Pass+1&2=3!',
          captcha: 'ab12',
          verificationToken: 'tok-123',
        );

        expect(result['success'], isTrue);
        final postReq = adapter.requests.firstWhere((r) => r.method == 'POST');
        expect(postReq.contentType, Headers.formUrlEncodedContentType);
        expect(postReq.data, isA<Map>());
        expect(postReq.data, isNot(isA<FormData>()));
        expect(postReq.headers['origin'], 'https://webapp.yuntech.edu.tw');
        expect(postReq.headers['referer'], SsoScraper.loginPageUrl);

        final body = postReq.data as Map;
        expect(body['__RequestVerificationToken'], 'tok-123');
        expect(body['pLoginName'], 'B11217990');
        expect(body['pLoginPassword'], 'My@Pass+1&2=3!');
        expect(body['pSecretString'], 'AB12');
        expect(body['pRememberMe'], 'true');
        expect(body['RedirectTo'], '');
        expect(body['auth_appid'], '');
        expect(body['auth_token'], '');
        expect(body['auth_sig'], '');
        expect(body['auth_ts'], '');
        expect(body['auth_nonce'], '');
        expect(body['auth_version'], '');
        expect(body.containsKey('ReturnUrl'), isFalse);
      },
    );

    test(
      'returns rejected with decoded message on HTTP 200 toastr.error',
      () async {
        final dio = Dio();
        dio.httpClientAdapter = FakeHtmlAdapter(
          (options) => htmlBody(
            r'<script>toastr.error(" \u0026#x932F;\u0026#x8AA4;\u0026#x7684;\u0026#x767B;\u0026#x5165;\u0026#x9A57;\u0026#x8B49;\u0026#x78BC; Invalid validation code.  ");</script>',
          ),
        );

        final result = await SsoScraper(dio).login(
          username: 'B11217990',
          password: 'pw',
          captcha: 'AAAA',
          verificationToken: 'tok',
        );

        expect(result['success'], isFalse);
        expect(result['status'], 'rejected');
        expect(result['serverMessage'], '錯誤的登入驗證碼 Invalid validation code.');
      },
    );

    test('returns error on HTTP 200 without validation/toastr error', () async {
      final dio = Dio();
      dio.httpClientAdapter = FakeHtmlAdapter(
        (options) => htmlBody('<html><body>Unexpected page</body></html>'),
      );

      final result = await SsoScraper(dio).login(
        username: 'B11217990',
        password: 'pw',
        captcha: 'AAAA',
        verificationToken: 'tok',
      );

      expect(result['success'], isFalse);
      expect(result['status'], 'error');
    });

    test('returns error when 302 redirects back to Account/Login', () async {
      final dio = Dio();
      dio.httpClientAdapter = FakeHtmlAdapter(
        (options) => _redirectBody('/YunTechSSO/Account/Login'),
      );

      final result = await SsoScraper(dio).login(
        username: 'B11217990',
        password: 'pw',
        captcha: 'AAAA',
        verificationToken: 'bad-tok',
      );

      expect(result['success'], isFalse);
      expect(result['status'], 'error');
    });

    test(
      'upgrades http:// redirect on same host to https:// and succeeds',
      () async {
        final dio = Dio();
        final adapter = FakeHtmlAdapter((options) {
          if (options.method == 'POST') {
            return _redirectBody('http://webapp.yuntech.edu.tw/YunTechSSO/');
          }
          return htmlBody('<html><body>Portal</body></html>');
        });
        dio.httpClientAdapter = adapter;

        final result = await SsoScraper(dio).login(
          username: 'B11217990',
          password: 'pw',
          captcha: 'AAAA',
          verificationToken: 'tok',
        );

        expect(result['success'], isTrue);
        final getReq = adapter.requests.firstWhere((r) => r.method == 'GET');
        expect(
          getReq.uri.toString(),
          'https://webapp.yuntech.edu.tw/YunTechSSO/',
        );
      },
    );

    test('handles TOTP challenge redirect to Account/Authenticator', () async {
      final dio = Dio();
      dio.httpClientAdapter = FakeHtmlAdapter((options) {
        if (options.method == 'POST') {
          return _redirectBody('/YunTechSSO/Account/Authenticator');
        }
        return htmlBody(
          '<form><input name="__RequestVerificationToken" value="mfa-tok-999" /></form>',
        );
      });

      final result = await SsoScraper(dio).login(
        username: 'B11217990',
        password: 'pw',
        captcha: 'AAAA',
        verificationToken: 'tok',
      );

      expect(result['success'], isFalse);
      expect(result['mfaRequired'], isTrue);
      expect(result['verificationToken'], 'mfa-tok-999');
    });
  });

  group('SsoScraper.submitTotp', () {
    test(
      'sends urlencoded Map body and Origin, handles login redirect',
      () async {
        final dio = Dio();
        final adapter = FakeHtmlAdapter(
          (options) => _redirectBody('/YunTechSSO/Account/Login'),
        );
        dio.httpClientAdapter = adapter;

        final result = await SsoScraper(
          dio,
        ).submitTotp(code: ' 123456 ', verificationToken: 'mfa-tok');

        expect(result['success'], isFalse);
        expect(result['status'], 'rejected');
        expect(result['restart'], isTrue);

        final postReq = adapter.requests.single;
        expect(postReq.contentType, Headers.formUrlEncodedContentType);
        expect(postReq.data, isA<Map>());
        expect(postReq.data, isNot(isA<FormData>()));
        expect(postReq.headers['origin'], 'https://webapp.yuntech.edu.tw');
        expect((postReq.data as Map)['ValidateCode'], '123456');
      },
    );

    test('follows redirect and succeeds when TOTP is valid', () async {
      final dio = Dio();
      final adapter = FakeHtmlAdapter((options) {
        if (options.method == 'POST') {
          return _redirectBody('/YunTechSSO/');
        }
        return htmlBody('<html><body>Home</body></html>');
      });
      dio.httpClientAdapter = adapter;

      final result = await SsoScraper(
        dio,
      ).submitTotp(code: '123456', verificationToken: 'mfa-tok');

      expect(result['success'], isTrue);
      final getReq = adapter.requests.firstWhere((r) => r.method == 'GET');
      expect(
        getReq.uri.toString(),
        'https://webapp.yuntech.edu.tw/YunTechSSO/',
      );
    });
  });
}
