import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:poe2_loot_tracker/qiandao_price_service.dart';

void main() {
  test('requests the international softcore season on both sources', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final baseUrl = 'http://127.0.0.1:${server.port}';
    final service = QiandaoPriceService(baseUrl: baseUrl, token: 'test');
    addTearDown(() => server.close(force: true));
    addTearDown(service.close);
    final requests = <Uri>[];
    server.listen((request) {
      requests.add(request.uri);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        '{"data":{"items":[{"spuName":"神圣石","rmbPrice":6.2}]}}',
      );
      request.response.close();
    });

    expect(await service.divineRmbPrice(), 6.2);
    expect(await service.divineRmbPrice(baseUrl: '$baseUrl/custom'), 6.2);
    expect(requests.map((uri) => uri.path), [
      '/v1/poe2/prices',
      '/custom/v1/poe2/prices',
    ]);
    expect(requests.map((uri) => uri.queryParameters['leagueId']), [
      '269603',
      '269603',
    ]);
  });

  test(
    'default needs its bundled key while a custom server key is optional',
    () {
      final service = QiandaoPriceService(
        baseUrl: 'https://default.example',
        token: '',
      );
      expect(service.configured(), isFalse);
      expect(
        service.configured(baseUrl: 'https://custom.example', token: ''),
        isTrue,
      );
      service.close();
    },
  );

  test('reads the Divine Orb RMB quote from the Qiandao envelope', () {
    expect(
      parseDivineRmbPrice('''
        {"code":"0","data":{"items":[
          {"spuName":"崇高石","rmbPrice":0.0017},
          {"spuName":"神圣石","rmbPrice":0.1922}
        ]}}
      '''),
      0.1922,
    );
  });

  test('rejects an envelope without a usable Divine Orb quote', () {
    expect(
      () => parseDivineRmbPrice(
        '{"code":"0","data":{"items":[{"spuName":"神圣石","rmbPrice":0}]}}',
      ),
      throwsFormatException,
    );
  });
}
