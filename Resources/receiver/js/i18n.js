// Receiver strings (I18N-2): English (base and fallback) and Brazilian Portuguese. ES5, no DOM at load time.
// The language follows the iPad (`navigator.languages`, else `navigator.language`): the first `en*` or `pt*` entry wins; none is English.
// Only what the user reads is translated; protocol codes, log events and log fields stay as they are.
// Static markup uses `data-i18n="key"` (text) and `data-i18n-attr="attr:key;attr2:key2"` (attributes); the
// English text stays in index.html as the initial content, so a page whose JS fails still reads in English.
(function (root) {
  'use strict';

  var IMM = root.IMM = root.IMM || {};

  var DICT = {
    en: {
      'meta.title': 'Tagpane',
      'meta.appTitle': 'Tagpane',
      'status.loading': 'Loading…',
      'status.connecting': 'Connecting…',
      'status.updating': 'Updating…',
      'status.pinInvalid': 'Enter the 6-digit code shown on the Mac.',
      'status.playing': 'Playing.',
      'status.videoReceived': 'Video received. Starting playback…',
      'status.negotiating': 'Setting up video…',
      'cap.status': 'Status',
      'cap.error': 'Error · {code}',
      'cap.diag': 'Diagnostics',
      'cap.pairing': 'Pairing',
      'cap.ready': 'Ready',
      'cap.pair': 'Tagpane · pairing',
      'title.idle': 'Tagpane',
      'title.diag': 'Connection details',
      'title.incompat': 'This browser can’t show this',
      'title.paired': 'Paired',
      'title.play': 'Tap to start',
      'title.pair': 'Pair this iPad',
      'title.revoked': 'This iPad was forgotten',
      'title.approve': 'Approve on the Mac',
      'title.connecting': 'Connecting to the Mac…',
      'title.busy': 'Display in use',
      'title.paused': 'Disconnected',
      'title.fatal': 'Can’t continue',
      'title.generic': 'Something went wrong',
      'lead.incompat': 'Tagpane needs features that were not found:',
      'lead.paired.ok': 'This iPad now connects on its own when you open Tagpane. No need to enter the code again.',
      'lead.paired.limit': 'This iPad won’t be remembered: device limit reached. Next time you’ll need to enter a new code.',
      'lead.paired.savefail': 'Paired, but the pairing couldn’t be saved on this iPad. Next time you’ll need to enter a new code.',
      'lead.rememberLimit': 'This iPad won’t be remembered: device limit reached.',
      'lead.pair': 'Enter the 6-digit code shown on the Mac and tap Pair.',
      'lead.approve': 'Click Approve in the Tagpane menu, in the Mac’s menu bar.',
      'lead.revoked': 'The Mac removed this device from its list. To use it again, pair it again.',
      'lead.play': 'The iPad needs a tap to start showing the video.',
      'lead.paused': 'The stream was ended on this iPad. The Mac is still ready.',
      'lead.replaced': 'Another session on this iPad took over the connection.',
      'lead.busy': 'Another device is using Tagpane right now. When it disconnects, this iPad joins on its own.',
      'lead.fatal': 'This browser or connection isn’t supported. Can’t continue.',
      'lead.auto': 'The iPad will try again on its own.',
      'lead.hdmi': 'The 1024 × 768 display wasn’t found or is set to another resolution. Check the Tagpane menu on the Mac.',
      'lead.outdated': 'Update needed: close and reopen Tagpane',
      'err.display.title': 'The Mac couldn’t stream',
      'err.permission.title': 'The Mac needs a permission',
      'err.permission.lead': 'On the Mac, open System Settings › Privacy & Security › Screen Recording and turn on Tagpane.',
      'err.codec.title': 'The Mac found no video codec',
      'err.codec.lead': 'The Mac has no codec this iPad can play. Update Tagpane on the Mac.',
      'err.stopped.title': 'The Mac stopped streaming',
      'err.helper.lead': 'The Mac’s screen capture ended.',
      'err.internal.lead': 'The Mac ran into an internal error.',
      'err.video.title': 'The video connection failed',
      'err.video.lead': 'Couldn’t open the video between the Mac and the iPad.',
      'err.sleep.title': 'The Mac went to sleep',
      'err.sleep.lead': 'Wake the Mac.',
      'err.network.title': 'The Mac’s network changed',
      'err.network.lead': 'The Mac switched networks. The iPad reconnects on its own in a moment.',
      'err.rate.title': 'Too many attempts',
      'err.rate.lead': 'Wait a moment.',
      'err.hidden.title': 'Paused',
      'err.lost.title': 'The Mac didn’t respond',
      'err.lost.lead': 'It may be asleep or off this Wi-Fi network.',
      'err.generic.lead': 'The Mac reported an error.',
      'reason.HOST_SLEEP': 'Mac asleep.',
      'reason.NETWORK_CHANGED': 'The Mac’s network changed.',
      'reason.DISPLAY_FAILED': 'Mac display unavailable.',
      'reason.ICE_FAILED': 'Media connection failed (ICE). Pair again.',
      'reason.CONNECTION_LOST': 'Mac offline or asleep.',
      'reason.RATE_LIMITED': 'Too many attempts. Wait.',
      'reason.HIDDEN': 'Paused while the app is in the background.',
      'pair.DEVICE_REVOKED': 'The Mac forgot this iPad. Pair again.',
      'pair.AUTH_FAILED': 'Wrong or expired code. Try again.',
      'pair.USER_REJECTED': 'Connection declined on the Mac.',
      'pair.TIMEOUT': 'Timed out. Ask for a new code on the Mac.',
      'pair.BAD_MESSAGE': 'Couldn’t pair. Try again.',
      'pair.CONNECTION_LOST': 'Connection lost while pairing. Enter the code again.',
      'pair.BUSY': 'Another device is using Tagpane. Try again when it disconnects.',
      'pair.again': 'Enter the code to pair again.',
      'pair.macError': 'Error on the Mac. Check the Tagpane menu.',
      'pair.macErrorCode': 'Error on the Mac ({code}). Check the Tagpane menu.',
      'btn.connect': 'Connect',
      'btn.continue': 'Continue',
      'btn.start': 'Start',
      'btn.disconnect': 'Disconnect',
      'btn.cancel': 'Cancel',
      'btn.back': 'Back',
      'btn.pair': 'Pair',
      'btn.pairAgain': 'Pair again',
      'btn.retry': 'Try now',
      'btn.diag': 'Diagnostics',
      'field.device': 'Device',
      'field.mac': 'Mac',
      'field.attempt': 'Attempt',
      'field.next': 'Next step',
      'field.last': 'Last session',
      'field.receiver': 'Receiver',
      'field.video': 'Video',
      'field.rate': 'Rate',
      'field.ice': 'Network (ICE)',
      'field.loss': 'Losses',
      'field.error': 'Last error',
      'field.session': 'Session',
      'pin.label': 'Code · on the Mac: Tagpane › Pair new iPad…',
      'video.label': 'Mac screen',
      'overlay.label': 'Stream controls',
      'overlay.live': 'Streaming',
      'overlay.since': ' · {d} ago',
      'attempt.next': '{n} · next in {s} s',
      'device.generic': 'This device',
      'check.ok': 'OK',
      'check.missing': 'Missing',
      'ice.connected': 'connected',
      'ice.checking': 'checking',
      'ice.new': 'new',
      'ice.disconnected': 'disconnected',
      'ice.failed': 'failed',
      'ice.closed': 'closed',
      'diag.receiver': '{version} · protocol {protocol}',
      'diag.packets': '{n} packets',
      'diag.none': 'none',
      'num.decimal': '.',
      'stats.line': 'Video {w}×{h} | fps {fps} | codec {codec} | ICE {ice}',
      'stats.na': 'n/a'
    },
    'pt-BR': {
      'meta.title': 'Tagpane',
      'meta.appTitle': 'Tagpane',
      'status.loading': 'Carregando…',
      'status.connecting': 'Conectando…',
      'status.updating': 'Atualizando…',
      'status.pinInvalid': 'Digite o código de 6 dígitos mostrado no Mac.',
      'status.playing': 'Reproduzindo.',
      'status.videoReceived': 'Vídeo recebido. Iniciando reprodução…',
      'status.negotiating': 'Negociando vídeo…',
      'cap.status': 'Status',
      'cap.error': 'Erro · {code}',
      'cap.diag': 'Diagnóstico',
      'cap.pairing': 'Pareamento',
      'cap.ready': 'Pronto',
      'cap.pair': 'Tagpane · pareamento',
      'title.idle': 'Tagpane',
      'title.diag': 'Detalhes da conexão',
      'title.incompat': 'Este navegador não consegue exibir',
      'title.paired': 'Pareado',
      'title.play': 'Toque para começar',
      'title.pair': 'Parear este iPad',
      'title.revoked': 'Este iPad foi esquecido',
      'title.approve': 'Aprove no Mac',
      'title.connecting': 'Conectando ao Mac…',
      'title.busy': 'Monitor em uso',
      'title.paused': 'Desconectado',
      'title.fatal': 'Não é possível continuar',
      'title.generic': 'Algo deu errado',
      'lead.incompat': 'O Tagpane precisa de recursos que não foram encontrados:',
      'lead.paired.ok': 'Este iPad agora conecta sozinho ao abrir o Tagpane. Não é preciso digitar o código de novo.',
      'lead.paired.limit': 'Este iPad não será lembrado: limite de aparelhos. Da próxima vez será preciso digitar um novo código.',
      'lead.paired.savefail': 'Pareado, mas não foi possível guardar o pareamento neste iPad. Da próxima vez será preciso digitar um novo código.',
      'lead.rememberLimit': 'Este iPad não será lembrado: limite de aparelhos.',
      'lead.pair': 'Digite o código de 6 dígitos mostrado no Mac e toque em Parear.',
      'lead.approve': 'Clique em Aprovar no menu do Tagpane, na barra de menus do Mac.',
      'lead.revoked': 'O Mac removeu este aparelho da lista. Para voltar a usar, pareie de novo.',
      'lead.play': 'O iPad precisa de um toque para começar a exibir o vídeo.',
      'lead.paused': 'A transmissão foi encerrada neste iPad. O Mac continua pronto.',
      'lead.replaced': 'Outra sessão deste iPad assumiu a conexão.',
      'lead.busy': 'Outro aparelho está usando o Tagpane agora. Quando ele desconectar, este iPad entra sozinho.',
      'lead.fatal': 'Este navegador ou conexão não é compatível. Não é possível continuar.',
      'lead.auto': 'O iPad tenta de novo sozinho.',
      'lead.hdmi': 'O monitor 1024 × 768 não foi encontrado ou está em outra resolução. Veja o menu do Tagpane no Mac.',
      'lead.outdated': 'Atualize: feche e abra o Tagpane',
      'err.display.title': 'O Mac não conseguiu transmitir',
      'err.permission.title': 'Falta uma permissão no Mac',
      'err.permission.lead': 'No Mac, abra Ajustes do Sistema › Privacidade e Segurança › Gravação de Tela e ative o Tagpane.',
      'err.codec.title': 'O Mac não achou um codec de vídeo',
      'err.codec.lead': 'O Mac não tem um codec compatível com este iPad. Atualize o Tagpane no Mac.',
      'err.stopped.title': 'O Mac parou de transmitir',
      'err.helper.lead': 'A captura de tela do Mac terminou.',
      'err.internal.lead': 'O Mac encontrou um erro interno.',
      'err.video.title': 'A conexão de vídeo falhou',
      'err.video.lead': 'Não foi possível abrir o vídeo entre o Mac e o iPad.',
      'err.sleep.title': 'O Mac foi para repouso',
      'err.sleep.lead': 'Acorde o Mac.',
      'err.network.title': 'A rede do Mac mudou',
      'err.network.lead': 'O Mac trocou de rede. O iPad reconecta sozinho em instantes.',
      'err.rate.title': 'Muitas tentativas',
      'err.rate.lead': 'Aguarde um instante.',
      'err.hidden.title': 'Em pausa',
      'err.lost.title': 'O Mac não respondeu',
      'err.lost.lead': 'Ele pode estar em repouso ou fora desta rede Wi-Fi.',
      'err.generic.lead': 'O Mac informou um erro.',
      'reason.HOST_SLEEP': 'Mac em repouso.',
      'reason.NETWORK_CHANGED': 'A rede do Mac mudou.',
      'reason.DISPLAY_FAILED': 'Monitor do Mac indisponível.',
      'reason.ICE_FAILED': 'Falha de conexão de mídia (ICE). Pareie novamente.',
      'reason.CONNECTION_LOST': 'Mac fora do ar ou em repouso.',
      'reason.RATE_LIMITED': 'Muitas tentativas. Aguarde.',
      'reason.HIDDEN': 'Em pausa enquanto o app está em segundo plano.',
      'pair.DEVICE_REVOKED': 'Este iPad foi esquecido pelo Mac. Pareie de novo.',
      'pair.AUTH_FAILED': 'Código incorreto ou expirado. Tente de novo.',
      'pair.USER_REJECTED': 'Conexão recusada no Mac.',
      'pair.TIMEOUT': 'Tempo esgotado. Peça um novo código no Mac.',
      'pair.BAD_MESSAGE': 'Não foi possível parear. Tente de novo.',
      'pair.CONNECTION_LOST': 'Conexão perdida durante o pareamento. Digite o código de novo.',
      'pair.BUSY': 'Outro aparelho está usando o Tagpane. Tente de novo quando ele desconectar.',
      'pair.again': 'Digite o código para parear de novo.',
      'pair.macError': 'Erro no Mac. Veja o menu do Tagpane.',
      'pair.macErrorCode': 'Erro no Mac ({code}). Veja o menu do Tagpane.',
      'btn.connect': 'Conectar',
      'btn.continue': 'Continuar',
      'btn.start': 'Começar',
      'btn.disconnect': 'Desconectar',
      'btn.cancel': 'Cancelar',
      'btn.back': 'Voltar',
      'btn.pair': 'Parear',
      'btn.pairAgain': 'Parear de novo',
      'btn.retry': 'Tentar agora',
      'btn.diag': 'Diagnóstico',
      'field.device': 'Aparelho',
      'field.mac': 'Mac',
      'field.attempt': 'Tentativa',
      'field.next': 'Próximo passo',
      'field.last': 'Última sessão',
      'field.receiver': 'Receptor',
      'field.video': 'Vídeo',
      'field.rate': 'Taxa',
      'field.ice': 'Rede (ICE)',
      'field.loss': 'Perdas',
      'field.error': 'Último erro',
      'field.session': 'Sessão',
      'pin.label': 'Código · no Mac: Tagpane › Parear novo iPad…',
      'video.label': 'Tela do Mac',
      'overlay.label': 'Controles da transmissão',
      'overlay.live': 'Transmitindo',
      'overlay.since': ' · há {d}',
      'attempt.next': '{n} · próxima em {s} s',
      'device.generic': 'Este aparelho',
      'check.ok': 'OK',
      'check.missing': 'Ausente',
      'ice.connected': 'conectado',
      'ice.checking': 'verificando',
      'ice.new': 'novo',
      'ice.disconnected': 'desconectado',
      'ice.failed': 'falhou',
      'ice.closed': 'fechado',
      'diag.receiver': '{version} · protocolo {protocol}',
      'diag.packets': '{n} pacotes',
      'diag.none': 'nenhum',
      'num.decimal': ',',
      'stats.line': 'Vídeo {w}×{h} | fps {fps} | codec {codec} | ICE {ice}',
      'stats.na': 'n/d'
    }
  };

  var BASE = 'en';

  // Any Portuguese tag (pt, pt-br, pt_BR, pt-PT) is pt-BR; everything else, or no tag, is English.
  function resolve(tag) {
    return /^pt([-_]|$)/i.test(String(tag || '')) ? 'pt-BR' : BASE;
  }

  // The first supported tag (en*, pt*) of the ordered list wins; with none, English.
  function resolveList(tags) {
    var i, tag;
    for (i = 0; i < tags.length; i++) {
      tag = String(tags[i] || '');
      if (/^pt([-_]|$)/i.test(tag)) { return 'pt-BR'; }
      if (/^en([-_]|$)/i.test(tag)) { return BASE; }
    }
    return BASE;
  }

  function resolveNavigator(nav) {
    if (!nav) { return BASE; }
    if (nav.languages && nav.languages.length) { return resolveList(nav.languages); }
    return resolve(nav.language);
  }

  var current = resolveNavigator(root.navigator);

  function setLocale(tag) { current = resolve(tag); return current; }
  function locale() { return current; }

  // `{name}` placeholders are replaced from `params`; a placeholder without a param stays visible.
  function interpolate(text, params) {
    if (!params) { return text; }
    return text.replace(/\{([A-Za-z0-9_]+)\}/g, function (whole, name) {
      return Object.prototype.hasOwnProperty.call(params, name) ? String(params[name]) : whole;
    });
  }

  // Current language, then English, then the key itself (a missing key must be visible, never blank).
  function t(key, params) {
    var own = Object.prototype.hasOwnProperty;
    var text = own.call(DICT[current], key) ? DICT[current][key] : own.call(DICT[BASE], key) ? DICT[BASE][key] : key;
    return interpolate(text, params);
  }

  // Fills the static markup: `data-i18n` (text) and `data-i18n-attr` ("attr:key;attr:key"), and sets <html lang>.
  function applyStatic(doc) {
    if (!doc || typeof doc.querySelectorAll !== 'function') { return 0; }
    var nodes = doc.querySelectorAll('[data-i18n],[data-i18n-attr]');
    var i, j, key, pairs, kv, n = 0;
    for (i = 0; i < nodes.length; i++) {
      key = nodes[i].getAttribute('data-i18n');
      if (key) { nodes[i].textContent = t(key); n++; }
      pairs = (nodes[i].getAttribute('data-i18n-attr') || '').split(';');
      for (j = 0; j < pairs.length; j++) {
        kv = pairs[j].split(':');
        if (kv.length === 2 && kv[0] && kv[1]) { nodes[i].setAttribute(kv[0], t(kv[1])); n++; }
      }
    }
    if (doc.documentElement) { doc.documentElement.lang = current; }
    return n;
  }

  IMM.i18n = {
    DICT: DICT,
    BASE: BASE,
    resolve: resolve,
    resolveNavigator: resolveNavigator,
    setLocale: setLocale,
    locale: locale,
    t: t,
    applyStatic: applyStatic
  };
})(typeof window !== 'undefined' ? window : this);
