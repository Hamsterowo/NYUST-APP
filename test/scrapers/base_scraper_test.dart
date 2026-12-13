import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yun_tool/services/scrapers/base_scraper.dart';

import 'fake_adapter.dart';

class _TestScraper extends BaseScraper {
  _TestScraper(super.dio);
}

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
  group('BaseScraper.extractJsRedirectUrl', () {
    test(
      'parses ASP.NET Core double-quoted redirectUrl with unicode ampersand',
      () {
        const html = r'''
        <script language="javascript" type="text/javascript">
          var redirectUrl = "https://webapp.yuntech.edu.tw/eStudent/LoginEndpoint.aspx?auth_appid=ESTUD\u0026auth_token=tok123";
          window.setTimeout(function () { window.location = redirectUrl; }, 10);
        </script>
      ''';

        expect(
          BaseScraper.extractJsRedirectUrl(html),
          'https://webapp.yuntech.edu.tw/eStudent/LoginEndpoint.aspx?auth_appid=ESTUD&auth_token=tok123',
        );
      },
    );

    test('parses legacy single-quoted redirectUrl', () {
      const html =
          "<script>var redirectUrl = '/eStudent/Default.aspx?a=1&b=2';</script>";

      expect(
        BaseScraper.extractJsRedirectUrl(html),
        '/eStudent/Default.aspx?a=1&b=2',
      );
    });

    test('parses const and let declarations', () {
      const constHtml = '<script>const redirectUrl = "/a";</script>';
      const letHtml = "<script>let redirectUrl = '/b';</script>";

      expect(BaseScraper.extractJsRedirectUrl(constHtml), '/a');
      expect(BaseScraper.extractJsRedirectUrl(letHtml), '/b');
    });

    test('returns null when no redirectUrl assignment exists', () {
      const html = '<html><body><script>var x = 1;</script></body></html>';

      expect(BaseScraper.extractJsRedirectUrl(html), isNull);
    });
  });

  group('BaseScraper.getWithRedirects', () {
    test('follows HTTP 302 then ASP.NET Core JS redirect to final page', () async {
      final dio = Dio();
      final adapter = FakeHtmlAdapter((options) {
        final url = options.uri.toString();
        if (url ==
            'https://webapp.yuntech.edu.tw/eStudent/EStud/Default.aspx') {
          return _redirectBody(
            'https://webapp.yuntech.edu.tw/YuntechSSO/Account/Login?auth_appid=ESTUD',
          );
        }
        if (url.contains('/YuntechSSO/Account/Login')) {
          return htmlBody(
            r'<script>var redirectUrl = "https://webapp.yuntech.edu.tw/eStudent/LoginEndpoint.aspx?auth_appid=ESTUD\u0026auth_token=tok123";</script>',
          );
        }
        if (url ==
            'https://webapp.yuntech.edu.tw/eStudent/LoginEndpoint.aspx?auth_appid=ESTUD&auth_token=tok123') {
          return htmlBody('<html><body>Final Student Page</body></html>');
        }
        return htmlBody('unexpected: $url', status: 404);
      });
      dio.httpClientAdapter = adapter;

      final response = await _TestScraper(dio).getWithRedirects(
        'https://webapp.yuntech.edu.tw/eStudent/EStud/Default.aspx',
      );

      expect(response.statusCode, 200);
      expect(response.data.toString(), contains('Final Student Page'));
      expect(adapter.requests.map((r) => r.uri.toString()).toList(), [
        'https://webapp.yuntech.edu.tw/eStudent/EStud/Default.aspx',
        'https://webapp.yuntech.edu.tw/YuntechSSO/Account/Login?auth_appid=ESTUD',
        'https://webapp.yuntech.edu.tw/eStudent/LoginEndpoint.aspx?auth_appid=ESTUD&auth_token=tok123',
      ]);
    });

    test('upgrades http:// redirect on same host to https://', () async {
      final dio = Dio();
      final adapter = FakeHtmlAdapter((options) {
        if (options.uri.toString() ==
            'https://webapp.yuntech.edu.tw/WebNewCAS/') {
          return _redirectBody(
            'http://webapp.yuntech.edu.tw/WebNewCAS/Home.aspx',
          );
        }
        return htmlBody('<html><body>HTTPS Home</body></html>');
      });
      dio.httpClientAdapter = adapter;

      final response = await _TestScraper(
        dio,
      ).getWithRedirects('https://webapp.yuntech.edu.tw/WebNewCAS/');

      expect(response.statusCode, 200);
      expect(
        adapter.requests.last.uri.toString(),
        'https://webapp.yuntech.edu.tw/WebNewCAS/Home.aspx',
      );
    });
  });
}
