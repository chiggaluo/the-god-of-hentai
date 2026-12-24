import 'package:flutter_test/flutter_test.dart';

import 'package:duanju_app/kiko/src/services/jasmr_web_adblock.dart';

void main() {
  group('JasmrWebAdBlock', () {
    test('allows Japanese ASMR pages and Cloudflare challenge URLs', () {
      expect(
        JasmrWebAdBlock.shouldAllowUrl('https://japaneseasmr.com/153271/'),
        isTrue,
      );
      expect(
        JasmrWebAdBlock.shouldAllowUrl(
          'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/',
        ),
        isTrue,
      );
      expect(JasmrWebAdBlock.shouldAllowUrl('about:blank'), isTrue);
    });

    test('blocks ad redirect hosts and non-http schemes', () {
      expect(
        JasmrWebAdBlock.shouldAllowUrl('https://a.pemsrv.com/ad-provider.js'),
        isFalse,
      );
      expect(
        JasmrWebAdBlock.shouldAllowUrl(
          'https://exdynsrv.com/v1/link.php?idzone=1',
        ),
        isFalse,
      );
      expect(
        JasmrWebAdBlock.shouldAllowUrl('https://magsrv.com/popunder1000.js'),
        isFalse,
      );
      expect(JasmrWebAdBlock.shouldAllowUrl('intent://ad'), isFalse);
    });

    test('injects popMagic neutralization and ad DOM cleanup script', () {
      final script = JasmrWebAdBlock.scriptSource;
      expect(script, contains("Object.defineProperty(window, 'open'"));
      expect(script, contains("Object.defineProperty(window, 'popMagic'"));
      expect(script, contains('ins[data-zoneid]'));
      expect(script, contains('.ai-viewports'));
      expect(script, contains('MutationObserver'));
      expect(script, contains('pemsrv.com'));
      expect(JasmrWebAdBlock.userScripts.length, 2);
    });
  });
}
