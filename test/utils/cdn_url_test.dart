import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const cosov =
      'https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/01/video.m4s'
      '?os=cosovbv&upsig=cosov-signature';
  const akamai =
      'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/01/video.m4s'
      '?os=akam&upsig=akamai-signature&hdnts=exp%3D123~hmac%3Dabc&x=one%2btwo';
  const mcdn = 'https://example.mcdn.bilivideo.cn:4483/v1/resource/video.m4s';

  setUp(() {
    VideoUtils.cdnService = CDNService.akamai;
    VideoUtils.disableAudioCDN = false;
  });

  test('Akamai selects its signed backup without changing any bytes', () {
    expect(VideoUtils.getCdnUrl([cosov, akamai]), akamai);
  });

  test('Akamai keeps a signed primary URL', () {
    expect(VideoUtils.getCdnUrl([akamai, cosov]), akamai);
  });

  test('Akamai finds its backup after a relay URL', () {
    expect(VideoUtils.getCdnUrl([mcdn, cosov, akamai]), akamai);
  });

  test('missing Akamai backup preserves the original primary URL', () {
    expect(VideoUtils.getCdnUrl([cosov]), cosov);
    expect(VideoUtils.getCdnUrl([mcdn, cosov]), mcdn);
  });

  test('Akamai selects the signed audio backup too', () {
    expect(VideoUtils.getCdnUrl([cosov, akamai], isAudio: true), akamai);
  });

  test('disabled audio CDN still keeps the original audio mirror', () {
    VideoUtils.disableAudioCDN = true;
    expect(VideoUtils.getCdnUrl([cosov, akamai], isAudio: true), cosov);
    expect(VideoUtils.getCdnUrl([cosov, akamai]), akamai);
  });

  test('base and backup selection retain their existing behavior', () {
    expect(
      VideoUtils.getCdnUrl([
        mcdn,
        cosov,
        akamai,
      ], defaultCDNService: CDNService.baseUrl),
      mcdn,
    );
    expect(
      VideoUtils.getCdnUrl([
        mcdn,
        cosov,
        akamai,
      ], defaultCDNService: CDNService.backupUrl),
      cosov,
    );
  });

  test('other configured mirrors retain their existing behavior', () {
    expect(
      VideoUtils.getCdnUrl([cosov, akamai], defaultCDNService: CDNService.ali),
      Uri.parse(cosov).replace(host: CDNService.ali.host).toString(),
    );
  });

  group('regional DASH backup', () {
    const original =
        'https://upos-sz-estgoss.bilivideo.com/upgcxcode/01/video.m4s?sig=one';
    const regional =
        'https://cn-jxjj-ct-01-03.bilivideo.com/upgcxcode/01/video.m4s?sig=two%2b2';

    setUp(() => VideoUtils.cdnService = CDNService.backupUrl);

    test(
      'automatic can use a regional primary when only the slow mirror remains',
      () {
        const automatic = CDNService.automatic;
        final offers = [regional, original];
        expect(
          VideoUtils.getCdnUrl(offers, defaultCDNService: automatic),
          regional,
        );
        expect(
          VideoUtils.getCdnUrl(
            offers,
            isAudio: true,
            defaultCDNService: automatic,
          ),
          regional,
        );
        expect(
          VideoUtils.getCdnUrl(offers, defaultCDNService: CDNService.backupUrl),
          original,
        );
        VideoUtils.disableAudioCDN = true;
        expect(
          VideoUtils.getCdnUrl(
            offers,
            isAudio: true,
            defaultCDNService: automatic,
          ),
          original,
        );
      },
    );

    test(
      'automatic keeps a usable backup and rejects incompatible primaries',
      () {
        const automatic = CDNService.automatic;
        final ali = regional.replaceFirst(
          'cn-jxjj-ct-01-03',
          'upos-sz-mirroralib',
        );
        final restored = regional.replaceFirst('ct-01-03', 'ct-01-07');
        for (final offers in [
          [regional, original, ali],
          [regional, original, restored],
        ]) {
          expect(
            VideoUtils.getCdnUrl(offers, defaultCDNService: automatic),
            offers.last,
          );
        }
        for (final first in [
          regional.replaceFirst('video.m4s', 'audio.m4s'),
          regional.replaceFirst('https:', 'http:'),
          regional.replaceFirst('bilivideo.com', 'bilivideo.com.example.org'),
          regional.replaceFirst('bilivideo.com', 'bilivideo.com:1443'),
          regional.replaceFirst('cn-jxjj', 'name@cn-jxjj'),
          '$regional&os=mcdn',
        ]) {
          expect(
            VideoUtils.getCdnUrl([
              first,
              original,
            ], defaultCDNService: automatic),
            original,
          );
        }
        expect(
          VideoUtils.getCdnUrl([regional, cosov], defaultCDNService: automatic),
          cosov,
        );
      },
    );

    test('selects the complete same-track backup in either backup order', () {
      for (final offers in [
        [mcdn, original, regional],
        [mcdn, regional, original],
      ]) {
        expect(VideoUtils.getCdnUrl(offers), regional);
        expect(VideoUtils.getCdnUrl(offers, isAudio: true), regional);
      }
    });

    test('uses the signed Ali backup only when no same-track regional backup exists', () {
      final ali = regional.replaceFirst(
        'cn-jxjj-ct-01-03',
        'upos-sz-mirroralib',
      );
      expect(VideoUtils.getCdnUrl([mcdn, original, ali]), ali);
      expect(VideoUtils.getCdnUrl([mcdn, original, ali, regional]), regional);
      expect(VideoUtils.getCdnUrl([mcdn, original, regional, ali]), regional);
      expect(VideoUtils.getCdnUrl([mcdn, original, '$ali&os=mcdn']), original);
      expect(
        VideoUtils.getCdnUrl([
          mcdn,
          original,
          ali.replaceFirst('video.m4s', 'other.m4s'),
        ]),
        original,
      );
      expect(
        VideoUtils.getCdnUrl([
          mcdn,
          original,
          ali.replaceFirst('mirroralib', 'mirrorali'),
        ]),
        original,
      );
    });

    test('keeps the original if the alternative is outside the policy', () {
      for (final other in [
        regional.replaceFirst('video.m4s', 'audio.m4s'),
        regional.replaceFirst('https:', 'http:'),
        regional.replaceFirst('bilivideo.com', 'bilivideo.com.example.org'),
        regional.replaceFirst('cn-jxjj', 'user@cn-jxjj'),
        regional.replaceFirst('bilivideo.com', 'bilivideo.com:1443'),
        '$regional&os=mcdn',
      ]) {
        expect(VideoUtils.getCdnUrl([mcdn, original, other]), original);
      }
      expect(VideoUtils.getCdnUrl([regional, original]), original);
      expect(VideoUtils.getCdnUrl([mcdn, cosov, regional]), cosov);
      VideoUtils.disableAudioCDN = true;
      expect(
        VideoUtils.getCdnUrl([mcdn, original, regional], isAudio: true),
        original,
      );
    });
  });

  test('Akamai hostname must match exactly', () {
    const lookalike =
        'https://upos-hz-mirrorakam.akamaized.net.example.com/video.m4s';
    expect(VideoUtils.getCdnUrl([cosov, lookalike, akamai]), akamai);
    expect(VideoUtils.getCdnUrl([cosov, lookalike]), cosov);
  });
}
