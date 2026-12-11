#!/usr/bin/env python3
"""Gera design/tagpane-prototipo.html (M1/D01, rodada 2, direção B · Etiqueta).

Regras do Safari 12 (docs/plano-produto.md §2.3): sem gap em flex, sem clamp(),
sem :is()/:where(), sem aspect-ratio, sem inset, sem <dialog>. JS só ES5.
Uso: python3 design/build_prototipo.py
"""
import html
import os

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tagpane-prototipo.html")

# ---------- tokens ----------
T = {
    "bg": "#141210", "paper": "#EFE6D2", "ink": "#1E1A14", "cap": "#5E5446",
    "rule": "#B9AB8F", "string": "#C2410C", "onbg": "#EFE6D2", "onbg2": "#A89D88",
    "ok": "#2F6B3A", "warn": "#8A4B00",
}


def lum(h):
    h = h.lstrip("#")
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    c = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]


def ratio(a, b):
    a, b = lum(a), lum(b)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)


def esc(s):
    return html.escape(s, quote=False)


# ---------- forma de etiqueta ----------
def tag_land(w, h, p, hole_bg=None, string=True):
    """Etiqueta deitada, ponta à esquerda, furo e barbante."""
    hy = h / 2
    hx = p - 32
    r = 16 if h > 300 else 11
    s = []
    s.append(f'<path d="M{p} 6 H{w-20} a14 14 0 0 1 14 14 V{h-20} a14 14 0 0 1 -14 14 H{p} L8 {hy:.0f} Z" '
             f'fill="{T["paper"]}" stroke="{T["paper"]}" stroke-width="10" stroke-linejoin="round"/>')
    s.append(f'<circle cx="{hx}" cy="{hy:.0f}" r="{r}" fill="{hole_bg or T["bg"]}"/>'
             f'<circle cx="{hx}" cy="{hy:.0f}" r="{r}" fill="none" stroke="{T["string"]}" stroke-width="4"/>')
    if string:
        # o barbante sai de fora da tela e termina dentro do furo, por cima do papel
        s.append(f'<path d="M-90 {hy-200:.0f} C -20 {hy-250:.0f}, {hx-60} {hy-150:.0f}, {hx} {hy:.0f}" '
                 f'fill="none" stroke="{T["string"]}" stroke-width="6" stroke-linecap="round"/>')
    return (f'<svg class="shape" width="{w}" height="{h}" viewBox="0 0 {w} {h}" aria-hidden="true" '
            f'style="overflow:visible">{"".join(s)}</svg>')


def tag_port(w, h, c):
    """Etiqueta em pé, cantos de cima chanfrados, furo no alto e barbante subindo."""
    hx = w / 2
    hy = 6 + c * 0.55
    s = [f'<path d="M{hx:.0f} {hy:.0f} C {hx-30:.0f} {hy-120:.0f}, {hx+60:.0f} {hy-170:.0f}, {hx+40:.0f} {hy-260:.0f}" '
         f'fill="none" stroke="{T["string"]}" stroke-width="6" stroke-linecap="round"/>',
         f'<path d="M6 {6+c} L{6+c} 6 H{w-6-c} L{w-6} {6+c} V{h-20} a14 14 0 0 1 -14 14 H20 a14 14 0 0 1 -14 -14 Z" '
         f'fill="{T["paper"]}" stroke="{T["paper"]}" stroke-width="10" stroke-linejoin="round"/>',
         f'<circle cx="{hx:.0f}" cy="{hy:.0f}" r="16" fill="{T["bg"]}"/>'
         f'<circle cx="{hx:.0f}" cy="{hy:.0f}" r="16" fill="none" stroke="{T["string"]}" stroke-width="4"/>',
         # o barbante passa por cima do furo
         f'<path d="M{hx:.0f} {hy:.0f} C {hx-30:.0f} {hy-120:.0f}, {hx+60:.0f} {hy-170:.0f}, {hx+40:.0f} {hy-260:.0f}" '
         f'fill="none" stroke="{T["string"]}" stroke-width="6" stroke-linecap="round"/>']
    return (f'<svg class="shape" width="{w}" height="{h}" viewBox="0 0 {w} {h}" aria-hidden="true" '
            f'style="overflow:visible">{"".join(s)}</svg>')


def card(orient, size, body):
    """Etiqueta posicionada na tela. size: 'big' | 'mid'."""
    if orient == "l":
        w, h, x, y, p = (896, 560, 64, 84, 150) if size == "big" else (760, 420, 132, 160, 130)
        return (f'<div class="tag" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px">{tag_land(w, h, p)}'
                f'<div class="body" style="left:{p+50}px;padding-top:{48 if size=="big" else 44}px">{body}</div></div>')
    w, h, x, y, c = (680, 660, 44, 190, 90) if size == "big" else (680, 540, 44, 250, 90)
    return (f'<div class="tag" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px">{tag_port(w, h, c)}'
            f'<div class="body" style="left:56px;padding:{c+70}px 56px 40px 0">{body}</div></div>')


def field(cap, val, cls=""):
    return f'<div class="field {cls}"><div class="cap">{esc(cap)}</div><div class="val">{esc(val)}</div></div>'


RULE = '<div class="rule"></div>'


def btns(*bs):
    out = []
    for label, kind in bs:
        out.append(f'<span class="btn {kind}" role="button">{esc(label)}</span>')
    return f'<div class="actions">{"".join(out)}</div>'


def pin(filled, cur=True, err=False):
    cells = []
    for i in range(6):
        d = filled[i] if i < len(filled) else ""
        cls = "empty" if not d else ""
        if cur and i == len(filled):
            cls += " cur"
        if err:
            cls += " err"
        cells.append(f'<span class="{cls.strip()}">{d or "&nbsp;"}</span>')
    return f'<div class="pin" aria-label="Código de 6 dígitos">{"".join(cells)}</div>'


DESK = ('<div class="desk"><div class="win"><div class="bar"><b></b><b></b><b></b></div><p></p><p class="s"></p><p></p>'
        '</div><div class="win win2"><div class="bar"><b></b><b></b><b></b></div><p></p><p class="s"></p></div></div>')
MAC = "my-mac.local"
DEV = "iPad mini · iOS 12.5.8"


def lead(t):
    return f'<p class="lead">{t}</p>'


# ---------- estados do iPad ----------
# (id, título curto, tamanho do cartão, corpo, extra fora do cartão)
def states():
    S = []
    S.append(("parear", "Parear (sem credencial)", "big",
              '<div class="cap">Tagpane · pareamento</div><h1>Parear este iPad</h1>' + RULE +
              field("Aparelho", DEV) + field("Mac", MAC) + RULE +
              '<div class="cap">Código · no Mac: Tagpane › Parear novo iPad…</div>' + pin("482") +
              btns(("Parear", "primary"))))
    S.append(("parear-erro", "Parear: código errado", "big",
              '<div class="cap">Tagpane · pareamento</div><h1>Parear este iPad</h1>' + RULE +
              field("Aparelho", DEV) + field("Mac", MAC) + RULE +
              '<div class="cap">Código · no Mac: Tagpane › Parear novo iPad…</div>' + pin("482913", cur=False, err=True) +
              '<div class="msg err" role="alert">Código incorreto. Restam 4 tentativas.</div>' +
              btns(("Parear", "primary"))))
    S.append(("aprovar", "Aguardando aprovação", "mid",
              '<div class="cap">Pareamento</div><h1>Aprove no Mac</h1>' +
              lead("Clique em <b>Aprovar</b> no menu do Tagpane, na barra de menus do Mac.") + RULE +
              field("Mac", MAC) + field("Pedido vale por", "4:12", "num") +
              btns(("Cancelar", "ghost"))))
    S.append(("pareado", "Pareado", "mid",
              '<div class="cap">Pareamento</div><h1>Pareado</h1>' +
              lead("Este iPad agora conecta sozinho ao abrir o Tagpane. Não é preciso digitar o código de novo.") + RULE +
              field("Mac", MAC) + field("Próximo passo", "Conectando…")))
    S.append(("conectando", "Conectando (nova tentativa)", "mid",
              '<div class="cap">Status</div><h1>Conectando ao Mac…</h1>' +
              '<div class="dots" role="img" aria-label="Conectando"><span></span><span></span><span></span></div>' + RULE +
              field("Mac", MAC) + field("Tentativa", "3 · próxima em 8 s", "num") +
              btns(("Tentar agora", "ghost"))))
    S.append(("indisponivel", "Mac indisponível", "mid",
              '<div class="cap">Status</div><h1>O Mac não respondeu</h1>' +
              lead("Ele pode estar em repouso ou fora desta rede Wi-Fi. O iPad tenta de novo sozinho.") + RULE +
              field("Mac", MAC) + field("Tentativa", "7 · próxima em 30 s", "num") +
              btns(("Tentar agora", "ghost"))))
    S.append(("ocupado", "Ocupado (outro aparelho)", "mid",
              '<div class="cap">Status</div><h1>Monitor em uso</h1>' +
              lead("Outro aparelho está usando o Tagpane agora. Quando ele desconectar, este iPad entra sozinho.") + RULE +
              field("Mac", MAC) + field("Nova tentativa", "em 30 s", "num")))
    S.append(("revogado", "Credencial revogada", "mid",
              '<div class="cap">Pareamento</div><h1>Este iPad foi esquecido</h1>' +
              lead("O Mac removeu este aparelho da lista. Para voltar a usar, pareie de novo.") + RULE +
              field("Mac", MAC) + btns(("Parear de novo", "primary"))))
    S.append(("falha-monitor", "Falha no Mac: monitor ausente", "mid",
              '<div class="cap">Erro · DISPLAY_FAILED</div><h1>O Mac não conseguiu transmitir</h1>' +
              lead("O monitor de 1024 × 768 não foi encontrado. Confira se o adaptador HDMI está ligado ao Mac.") + RULE +
              field("Mac", MAC) + field("Tentativa", "em 15 s", "num") + btns(("Tentar agora", "ghost"))))
    S.append(("falha-permissao", "Falha no Mac: sem permissão", "mid",
              '<div class="cap">Erro · PERMISSION</div><h1>Falta uma permissão no Mac</h1>' +
              lead("No Mac, abra Ajustes do Sistema › Privacidade e Segurança › Gravação de Tela e ative o Tagpane.") + RULE +
              field("Mac", MAC) + btns(("Tentar agora", "ghost"))))
    S.append(("tocar", "Toque para começar (autoplay)", "mid",
              '<div class="cap">Pronto</div><h1>Toque para começar</h1>' +
              lead("O iPad precisa de um toque para começar a exibir o vídeo.") + RULE +
              field("Mac", MAC) + btns(("Começar", "primary big"))))
    S.append(("pausado", "Desconectado pelo usuário", "mid",
              '<div class="cap">Status</div><h1>Desconectado</h1>' +
              lead("A transmissão foi encerrada neste iPad. O Mac continua pronto.") + RULE +
              field("Mac", MAC) + field("Última sessão", "38 min · 29 fps", "num") +
              btns(("Conectar", "primary"))))
    S.append(("incompativel", "Navegador incompatível", "big",
              '<div class="cap">Diagnóstico</div><h1>Este navegador não consegue exibir</h1>' +
              lead("O Tagpane precisa de recursos que não foram encontrados:") + RULE +
              '<ul class="checks"><li class="bad"><b>Ausente</b> RTCPeerConnection (WebRTC)</li>'
              '<li class="good"><b>OK</b> Vídeo H.264</li><li class="good"><b>OK</b> WebSocket seguro</li></ul>' + RULE +
              field("Navegador", "Safari 12.1 · iOS 12.5.8")))
    S.append(("diagnostico", "Diagnóstico", "big",
              '<div class="cap">Diagnóstico</div><h1>Detalhes da conexão</h1>' + RULE +
              '<div class="grid2">' +
              field("Receptor", "1.0.0 · protocolo 2") + field("Mac", MAC) +
              field("Vídeo", "H.264 · 1024 × 768") + field("Taxa", "29 fps · 1,4 Mbps", "num") +
              field("Rede (ICE)", "conectado · host/udp") + field("Perdas", "0,2 %", "num") +
              field("Último erro", "nenhum") + field("Sessão", "12 min", "num") +
              '</div>' + btns(("Voltar", "ghost"))))
    return S


def ipad_screen(sid, orient):
    cls = "screen B" + (" port" if orient == "p" else "")
    if sid == "transmitindo":
        return f'<div class="{cls}" data-s="{sid}">{DESK}</div>'
    if sid == "transmitindo-painel":
        if orient == "l":
            ov = (f'<div class="tag ov-tag">{tag_land(430, 150, 80, hole_bg="#3b4a5a", string=False)}'
                  '<div class="body" style="left:110px;padding-top:22px">'
                  '<div class="cap">Transmitindo</div><div class="val num">29 fps · 1,4 Mbps</div>'
                  f'<div class="cap" style="margin-top:10px">{MAC} · há 12 min</div></div></div>')
        else:
            ov = (f'<div class="tag ov-tag">{tag_land(430, 150, 80, hole_bg="#3b4a5a", string=False)}'
                  '<div class="body" style="left:110px;padding-top:22px">'
                  '<div class="cap">Transmitindo</div><div class="val num">29 fps · 1,4 Mbps</div>'
                  f'<div class="cap" style="margin-top:10px">{MAC} · há 12 min</div></div></div>')
        return (f'<div class="{cls}" data-s="{sid}">{DESK}{ov}<div class="ov-bot">'
                '<span class="btn ghost light" role="button">Diagnóstico</span>'
                '<span class="btn primary" role="button">Desconectar</span></div></div>')
    if sid == "abertura":
        return (f'<div class="{cls}" data-s="{sid}"><div class="splash">'
                f'{icon_ios(150)}<div class="cap" style="color:{T["onbg2"]};margin-top:22px">Tagpane</div></div></div>')
    for s_id, _t, size, body in states():
        if s_id == sid:
            return (f'<div class="{cls}" data-s="{sid}">{card(orient, size, body)}'
                    '<div class="brandline"><b>Tagpane</b></div></div>')
    raise KeyError(sid)


# ---------- ícones ----------
def icon_ios(px):
    return (f'<svg class="ios-ico" width="{px}" height="{px}" viewBox="0 0 120 120" role="img" aria-label="Ícone do Tagpane">'
            f'<rect width="120" height="120" fill="{T["bg"]}"/>'
            f'<path d="M40 30 H104 a6 6 0 0 1 6 6 V90 a6 6 0 0 1 -6 6 H40 L18 63 Z" fill="{T["paper"]}" stroke="{T["paper"]}" stroke-width="5" stroke-linejoin="round"/>'
            f'<circle cx="36" cy="63" r="6" fill="{T["bg"]}"/>'
            f'<path d="M6 20 C 14 4, 32 8, 36 63" fill="none" stroke="{T["string"]}" stroke-width="4" stroke-linecap="round"/>'
            f'<rect x="54" y="44" width="46" height="31" rx="3" fill="{T["ink"]}"/>'
            f'<rect x="54" y="80" width="26" height="5" rx="2.5" fill="#9C917C"/></svg>')


def icon_mac(px):
    return (f'<svg width="{px}" height="{px}" viewBox="0 0 168 168" role="img" aria-label="Ícone do Tagpane no Mac">'
            '<defs><linearGradient id="gm" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#221E1A"/><stop offset="1" stop-color="#110F0D"/></linearGradient></defs>'
            '<rect x="8" y="8" width="152" height="152" rx="36" fill="url(#gm)"/>'
            f'<path d="M58 44 H140 a8 8 0 0 1 8 8 V124 a8 8 0 0 1 -8 8 H58 L30 88 Z" fill="{T["paper"]}" stroke="{T["paper"]}" stroke-width="6" stroke-linejoin="round"/>'
            f'<circle cx="54" cy="88" r="8" fill="#141210"/>'
            f'<path d="M18 36 C 30 14, 50 22, 54 88" fill="none" stroke="{T["string"]}" stroke-width="5" stroke-linecap="round"/>'
            f'<rect x="76" y="62" width="60" height="40" rx="4" fill="{T["ink"]}"/>'
            '<rect x="76" y="110" width="36" height="6" rx="3" fill="#9C917C"/></svg>')


# glifo da barra de menus (template, monocromático)
GLYPHS = {
    "idle": '<path d="M16 3 H58 a3 3 0 0 1 3 3 V34 a3 3 0 0 1 -3 3 H16 L3 20 Z" fill="none" stroke="currentColor" stroke-width="3.5" stroke-linejoin="round"/><circle cx="15" cy="20" r="3.4" fill="currentColor"/><rect x="26" y="12" width="26" height="16" rx="2" fill="none" stroke="currentColor" stroke-width="3"/>',
    "live": '<path d="M16 3 H58 a3 3 0 0 1 3 3 V34 a3 3 0 0 1 -3 3 H16 L3 20 Z" fill="none" stroke="currentColor" stroke-width="3.5" stroke-linejoin="round"/><circle cx="15" cy="20" r="3.4" fill="currentColor"/><rect x="25" y="11" width="28" height="18" rx="2" fill="currentColor"/>',
    "ask": '<path d="M16 3 H44 M58 16 V34 a3 3 0 0 1 -3 3 H16 L3 20 M16 3 L3 20" fill="none" stroke="currentColor" stroke-width="3.5" stroke-linejoin="round" stroke-linecap="round"/><circle cx="15" cy="20" r="3.4" fill="currentColor"/><rect x="26" y="14" width="22" height="14" rx="2" fill="none" stroke="currentColor" stroke-width="3"/><circle cx="56" cy="6" r="6" fill="currentColor"/>',
    "busy": '<path d="M16 3 H58 a3 3 0 0 1 3 3 V34 a3 3 0 0 1 -3 3 H16 L3 20 Z" fill="none" stroke="currentColor" stroke-width="3.5" stroke-linejoin="round"/><circle cx="15" cy="20" r="3.4" fill="currentColor"/><circle cx="30" cy="20" r="3" fill="currentColor"/><circle cx="40" cy="20" r="3" fill="currentColor"/><circle cx="50" cy="20" r="3" fill="currentColor"/>',
    "warn": '<path d="M16 3 H58 a3 3 0 0 1 3 3 V34 a3 3 0 0 1 -3 3 H16 L3 20 Z" fill="none" stroke="currentColor" stroke-width="3.5" stroke-linejoin="round"/><circle cx="15" cy="20" r="3.4" fill="currentColor"/><rect x="37" y="9" width="5" height="14" rx="2.5" fill="currentColor"/><circle cx="39.5" cy="29" r="3" fill="currentColor"/>',
    "offline": '<path d="M16 3 H58 a3 3 0 0 1 3 3 V34 a3 3 0 0 1 -3 3 H16 L3 20 Z" fill="none" stroke="currentColor" stroke-width="3.5" stroke-linejoin="round" stroke-dasharray="6 5"/><circle cx="15" cy="20" r="3.4" fill="currentColor"/>',
}


def glyph(kind, w=26, h=16, color="#1d1d1f"):
    return (f'<svg width="{w}" height="{h}" viewBox="0 0 64 40" style="color:{color};vertical-align:-3px" '
            f'aria-hidden="true">{GLYPHS[kind]}</svg>')


# ---------- menu do Mac ----------
def menu(state):
    m = {
        "aguardando": ("idle", [("st", f"Pronto em {MAC}"), ("dim", "Nenhum iPad conectado")], ["parear"]),
        "pin": ("idle", [("st", f"Pronto em {MAC}"), ("pin", "482 913"), ("dim", "Digite este código no iPad · vale 4:12")], ["cancelar"]),
        "pedido": ("ask", [("st", "Um iPad pede acesso"), ("dim", f"{DEV} · 192.168.1.20"), ("act", "Aprovar"), ("act", "Recusar")], []),
        "conectando": ("busy", [("st", "Conectando ao iPad…"), ("dim", DEV)], ["parar"]),
        "transmitindo": ("live", [("st", "Transmitindo"), ("dim", "iPad mini · 29 fps · 1,4 Mbps · 12 min")], ["parar"]),
        "permissao": ("warn", [("st", "Falta a permissão de Gravação de Tela"), ("act", "Abrir Ajustes do Sistema…")], ["parear"]),
        "dummy": ("warn", [("st", "Monitor 1024 × 768 não encontrado"), ("dim", "Ligue o adaptador HDMI ao Mac"), ("act", "Ajuda…")], ["parear"]),
        "semrede": ("offline", [("st", "Sem rede local"), ("dim", "Volta sozinho quando a Wi-Fi voltar")], []),
        "certificado": ("warn", [("st", f"Pronto em {MAC}"), ("dim", "Certificado vence em 12 dias"), ("act", "Como renovar…")], ["parear"]),
        "erro": ("warn", [("st", "O servidor não iniciou"), ("dim", "PORT_IN_USE · a porta 8443 já está em uso"), ("act", "Tentar de novo")], []),
    }[state]
    g, lines, extra = m
    rows = []
    for kind, text in lines:
        if kind == "st":
            rows.append(f'<div class="st">{esc(text)}</div>')
        elif kind == "dim":
            rows.append(f'<div class="dim">{esc(text)}</div>')
        elif kind == "pin":
            rows.append(f'<div class="pinrow">{esc(text)}</div>')
        else:
            rows.append(f'<div>{esc(text)}</div>')
    rows.append('<div class="sep"></div>')
    if "parear" in extra:
        rows.append('<div>Parear novo iPad…</div>')
    if "cancelar" in extra:
        rows.append('<div>Cancelar pareamento</div>')
    if "parar" in extra:
        rows.append('<div>Parar transmissão</div>')
    rows.append('<div>Aparelhos <span class="k">›</span></div><div class="sep"></div>'
                '<div>✓ Iniciar com o macOS</div><div>Preferências… <span class="k">⌘,</span></div>'
                '<div class="sep"></div><div>Sair do Tagpane <span class="k">⌘Q</span></div>')
    return (f'<div class="macmenu"><div class="menubar"><span>Wi-Fi</span><span class="on">{glyph(g)}</span>'
            f'<span>ter 9 dez 09:40</span></div><div class="menu">{"".join(rows)}</div></div>')


# ---------- janela de Preferências (macOS) ----------
TABS = [("geral", "Geral"), ("aparelhos", "Aparelhos"), ("rede", "Rede e certificado"), ("sobre", "Sobre")]


def prefs(tab):
    bar = "".join(
        f'<span class="tb{" sel" if t == tab else ""}"><i>{ {"geral":"⚙","aparelhos":"▭","rede":"⌁","sobre":"ⓘ"}[t] }</i>{esc(n)}</span>'
        for t, n in TABS)
    if tab == "geral":
        body = ('<div class="pr"><label>Inicialização</label><div><span class="cb on"></span>Iniciar com o macOS'
                '<div class="hint">O macOS pode pedir aprovação em Itens de Início.</div></div></div>'
                '<div class="pr"><label>Gravação de Tela</label><div><span class="ok">●</span> Permitida</div></div>'
                '<div class="pr"><label>Monitor</label><div>HDP-V104 · 1024 × 768 · detectado</div></div>'
                '<div class="pr"><label>Ao conectar</label><div><span class="cb on"></span>Mostrar aviso quando um iPad conectar</div></div>')
    elif tab == "aparelhos":
        body = ('<table class="list"><tr><th>Aparelho</th><th>Último acesso</th><th>IP</th><th></th></tr>'
                '<tr><td>iPad mini · iOS 12.5.8</td><td>agora · transmitindo</td><td>192.168.1.20</td><td><span class="mb">Esquecer…</span></td></tr>'
                '<tr><td>iPad · iOS 12.5.1</td><td>há 3 dias</td><td>192.168.1.41</td><td><span class="mb">Esquecer…</span></td></tr></table>'
                '<div class="foot"><span class="mb">Parear novo iPad…</span><span class="hint" style="margin-left:12px">Esquecer desconecta o aparelho e exige novo pareamento.</span></div>')
    elif tab == "rede":
        body = ('<div class="pr"><label>Endereço para o iPad</label><div><b>https://my-mac.local:8443</b>'
                '<div class="qr" aria-label="QR code do endereço"></div></div></div>'
                '<div class="pr"><label>Rede</label><div>Wi-Fi (en1) · 192.168.1.33</div></div>'
                '<div class="pr"><label>Certificado</label><div>válido até 12/12/2027 · Tagpane Local CA'
                '<div style="margin-top:8px"><span class="mb">Exportar CA para o iPad…</span></div></div></div>')
    else:
        body = (f'<div class="about">{icon_mac(96)}<div><div class="an">Tagpane</div><div class="hint">Versão 1.0.0 (42)</div>'
                '<p>Transforma um iPad antigo em segundo monitor do Mac, pelo Wi-Fi.</p>'
                '<p class="hint">Dedicado à minha filha, que prova todas as etiquetas da casa.</p>'
                '<div><span class="mb">Licenças de terceiros…</span></div></div></div>')
    return (f'<div class="win-mac"><div class="tl"><b></b><b></b><b></b><span>{esc(dict(TABS)[tab])}</span></div>'
            f'<div class="toolbar">{bar}</div><div class="pane">{body}</div></div>')


def primeiros_passos():
    items = [("ok", "Gravação de Tela permitida", ""),
             ("ok", "Monitor 1024 × 768 detectado", "HDP-V104"),
             ("ok", "Certificado válido", "até 12/12/2027"),
             ("todo", "Instalar a autoridade no iPad", "Exportar CA… e abrir no iPad por AirDrop"),
             ("todo", "Abrir no iPad e adicionar à Tela de Início", "https://my-mac.local:8443")]
    rows = "".join(
        f'<div class="step {k}"><span class="mark">{"✓" if k == "ok" else ""}</span><div><b>{esc(t)}</b>'
        f'<div class="hint">{esc(d)}</div></div></div>' for k, t, d in items)
    return (f'<div class="win-mac"><div class="tl"><b></b><b></b><b></b><span>Primeiros passos</span></div>'
            f'<div class="pane"><div class="about" style="margin-bottom:14px">{icon_mac(64)}<div><div class="an">Bem-vindo ao Tagpane</div>'
            '<div class="hint">Cinco passos, uma vez só. Depois o iPad conecta sozinho.</div></div></div>'
            f'{rows}<div class="foot" style="text-align:right"><span class="mb">Mais tarde</span> '
            '<span class="mb def">Exportar CA…</span></div></div></div>')


# ---------- CSS ----------
CSS = """
html,body{margin:0;padding:0}
body{background:#1c1c1e;color:#f2f2f4;font-family:-apple-system,"Helvetica Neue",Helvetica,Arial,sans-serif;-webkit-text-size-adjust:100%}
.board{max-width:1440px;margin:0 auto;padding:32px 24px 80px}
.board>header h1{font-size:28px;margin:0 0 6px;letter-spacing:-.3px}
.board>header p{margin:0;color:#b4b4ba;font-size:17px;line-height:1.45;max-width:820px}
.sec{margin-top:44px;padding-top:22px;border-top:1px solid #3a3a3e}
.sec h2{font-size:22px;margin:0 0 6px}
.sec .why{margin:0 0 18px;color:#b4b4ba;font-size:16px;line-height:1.45;max-width:860px}
.cell{display:inline-block;vertical-align:top;margin:0 18px 24px 0}
.cell figcaption{font-size:13px;color:#8e8e93;margin-top:8px;max-width:430px}
.cell figcaption a{color:#e8a27a}
.thumb{width:384px;height:288px;overflow:hidden;border-radius:10px;position:relative;cursor:pointer;box-shadow:0 0 0 1px #3a3a3e}
.thumb.p{width:216px;height:288px}
.thumb>.screen{position:absolute;top:0;left:0;transform:scale(.375);transform-origin:0 0}
.thumb.p>.screen{transform:scale(.28125)}
.zoomed{position:fixed;top:0;left:0;right:0;bottom:0;z-index:50;background:#000;overflow:auto}
.zoomed>.screen{position:relative;transform:none;margin:0 auto}
.hint-z{position:fixed;z-index:51;top:8px;right:12px;font-size:13px;color:#fff;background:rgba(0,0,0,.6);padding:6px 10px;border-radius:6px;display:none}
body.has-zoom .hint-z{display:block}
body.solo{background:#000}
body.solo .board{display:none}
body.solo .screen{margin:0 auto}

/* tokens */
table.tk{border-collapse:collapse;font-size:14px;margin-bottom:8px}
table.tk td,table.tk th{padding:6px 14px 6px 0;text-align:left;vertical-align:middle}
table.tk th{color:#8e8e93;font-weight:500}
.sw{display:inline-block;width:18px;height:18px;border-radius:4px;vertical-align:-4px;margin-right:6px;border:1px solid rgba(255,255,255,.25)}
.pass{color:#7fd18b}.fail{color:#ff8a7a}

/* ===== tela do iPad, direção B ===== */
.screen{width:1024px;height:768px;position:relative;overflow:hidden}
.screen.port{width:768px;height:1024px}
.screen *{box-sizing:border-box}
.B{background:#141210;color:#EFE6D2;font-family:-apple-system,"Helvetica Neue",sans-serif}
.B .tag{position:absolute}
.B .tag svg.shape{position:absolute;top:0;left:0}
.B .tag .body{position:absolute;top:0;bottom:0;right:0;padding:48px 52px 40px 0;color:#1E1A14}
.B .cap{font-family:Menlo,"Courier New",monospace;font-size:14px;letter-spacing:1.6px;text-transform:uppercase;color:#5E5446}
.B h1{font-size:40px;font-weight:800;letter-spacing:-.5px;line-height:1.1;margin:6px 0 0;color:#1E1A14}
.B .lead{font-size:20px;line-height:1.45;margin:14px 0 0;color:#1E1A14;max-width:560px}
.B .lead b{font-weight:700}
.B .val{font-size:21px;font-weight:600;margin:4px 0 0}
.B .num .val,.B .val.num{font-variant-numeric:tabular-nums}
.B .rule{height:0;border-top:2px dashed #B9AB8F;margin:22px 0}
.B .field{display:inline-block;vertical-align:top;margin:0 44px 0 0}
.B .grid2 .field{width:46%;margin:0 0 18px}
.B .actions{margin-top:28px}
.B .actions .btn{margin-right:12px}
.B .btn{display:inline-block;font-size:20px;font-weight:700;padding:15px 28px;border-radius:10px;min-height:44px}
.B .btn.primary{background:#C2410C;color:#fff}
.B .btn.big{font-size:24px;padding:20px 44px}
.B .btn.ghost{background:transparent;color:#1E1A14;box-shadow:inset 0 0 0 2px #1E1A14}
.B .btn.ghost.light{background:#EFE6D2;box-shadow:none}
.B .pin{margin:10px 0 0}
.B .pin span{display:inline-block;vertical-align:top;width:64px;height:80px;line-height:80px;text-align:center;font-family:Menlo,monospace;font-size:40px;font-weight:700;color:#1E1A14;border-bottom:4px solid #1E1A14;margin-right:14px;font-variant-numeric:tabular-nums}
.B .pin span.empty{border-bottom-color:#B9AB8F}
.B .pin span.cur{border-bottom-color:#C2410C}
.B .pin span.err{color:#9A2A0A;border-bottom-color:#9A2A0A}
.B .msg{margin-top:12px;font-size:18px;font-weight:600}
.B .msg.err{color:#9A2A0A}
.B .checks{list-style:none;margin:0;padding:0;font-size:19px}
.B .checks li{margin:0 0 10px}
.B .checks b{display:inline-block;width:92px;font-family:Menlo,monospace;font-size:14px;letter-spacing:1.4px;text-transform:uppercase}
.B .checks .bad b{color:#9A2A0A}.B .checks .good b{color:#2F6B3A}
.B .dots{margin:18px 0 4px}
.B .dots span{display:inline-block;width:14px;height:14px;border-radius:7px;background:#C2410C;margin-right:10px;animation:pulse 1.2s ease-in-out infinite}
.B .dots span+span{animation-delay:.2s}.B .dots span+span+span{animation-delay:.4s}
.B .brandline{position:absolute;left:64px;bottom:36px;font-family:Menlo,monospace;font-size:14px;letter-spacing:1.6px;text-transform:uppercase;color:#A89D88}
.B .brandline b{color:#EFE6D2}
.B.port .brandline{left:44px}
.B .ov-tag{position:absolute;top:24px;right:24px;width:430px;height:150px}
.B .ov-tag .body{padding:22px 26px 0 0}
.B .ov-bot{position:absolute;right:24px;bottom:24px}
.B .ov-bot .btn{margin-left:12px;font-size:18px;padding:13px 22px}
.B .splash{position:absolute;top:50%;left:0;right:0;margin-top:-110px;text-align:center}
.B .splash .ios-ico{border-radius:34px}
.B.port .h1fit h1{font-size:36px}
.B.port .pin span{width:54px;height:72px;line-height:72px;font-size:36px;margin-right:10px}
.B.port .lead{font-size:19px}
/* área de trabalho de exemplo */
.desk{position:absolute;top:0;left:0;right:0;bottom:0;background:#3b4a5a}
.desk .win{position:absolute;top:90px;left:120px;width:620px;height:470px;background:#f5f5f7;border-radius:10px;box-shadow:0 20px 50px rgba(0,0,0,.35)}
.desk .win .bar{height:38px;background:#e4e4e8;border-radius:10px 10px 0 0}
.desk .win .bar b{display:inline-block;width:12px;height:12px;border-radius:6px;margin:13px 0 0 12px;background:#ff5f57}
.desk .win .bar b+b{background:#febc2e;margin-left:8px}.desk .win .bar b+b+b{background:#28c840}
.desk .win p{margin:26px 34px 0;height:12px;background:#d6d6dc;border-radius:6px}
.desk .win p.s{width:55%}
.desk .win2{top:260px;left:540px;width:380px;height:300px}
.port .desk .win{left:60px;width:560px}.port .desk .win2{left:300px;top:560px}

/* ===== Mac ===== */
.macmenu{display:inline-block;vertical-align:top;margin:0 22px 26px 0;width:420px}
.menubar{width:420px;background:rgba(236,236,240,.94);color:#1d1d1f;height:28px;border-radius:8px 8px 0 0;font-size:13px;text-align:right;padding-right:8px;box-sizing:border-box}
.menubar span{display:inline-block;line-height:28px;margin-left:14px;vertical-align:middle}
.menubar .on{background:rgba(0,0,0,.14);border-radius:5px;padding:0 6px}
.menu{width:300px;margin-left:110px;background:rgba(242,242,246,.98);color:#1d1d1f;border-radius:10px;box-shadow:0 12px 40px rgba(0,0,0,.45);padding:5px 0;font-size:13.5px}
.menu div{padding:3px 14px;line-height:20px}
.menu .dim{color:#6e6e73;font-size:12.5px}
.menu .st{font-weight:600}
.menu .pinrow{font-family:Menlo,monospace;font-size:24px;font-weight:700;letter-spacing:3px;padding:6px 14px}
.menu .sep{height:0;border-top:1px solid #d2d2d7;margin:5px 0;padding:0}
.menu .k{float:right;color:#86868b}
.glyphs span{display:inline-block;margin:0 18px 10px 0;font-size:13px;color:#b4b4ba}
.glyphs .chip{display:inline-block;background:#ececf0;border-radius:6px;padding:6px 10px;margin-right:6px}
.glyphs .chip.dark{background:#2c2c2e}
.win-mac{display:inline-block;vertical-align:top;width:600px;margin:0 22px 26px 0;background:#f6f6f8;color:#1d1d1f;border-radius:12px;box-shadow:0 0 0 1px rgba(0,0,0,.25),0 16px 50px rgba(0,0,0,.5);font-size:13px;overflow:hidden}
.win-mac .tl{height:30px;line-height:30px;text-align:center;font-weight:600;position:relative;background:#ececf0}
.win-mac .tl b{position:absolute;top:9px;width:12px;height:12px;border-radius:6px;background:#ff5f57;left:12px}
.win-mac .tl b+b{background:#febc2e;left:32px}.win-mac .tl b+b+b{background:#28c840;left:52px}
.win-mac .toolbar{background:#ececf0;text-align:center;padding:4px 0 8px;border-bottom:1px solid #d2d2d7}
.win-mac .tb{display:inline-block;width:110px;padding:5px 0;border-radius:7px;color:#3a3a3c;font-size:12px}
.win-mac .tb i{display:block;font-style:normal;font-size:18px;line-height:22px}
.win-mac .tb.sel{background:rgba(0,0,0,.08);color:#0058d0}
.win-mac .pane{padding:20px 24px;min-height:210px}
.win-mac .pr{margin:0 0 14px}
.win-mac .pr label{display:inline-block;width:150px;text-align:right;padding-right:14px;color:#3a3a3c;vertical-align:top;box-sizing:border-box}
.win-mac .pr>div{display:inline-block;width:370px;vertical-align:top}
.win-mac .hint{color:#6e6e73;font-size:12px;margin-top:3px}
.win-mac .cb{display:inline-block;width:14px;height:14px;border-radius:4px;background:#fff;box-shadow:inset 0 0 0 1px #b0b0b5;vertical-align:-2px;margin-right:7px}
.win-mac .cb.on{background:#0a6cdf;box-shadow:none}
.win-mac .ok{color:#28a745}
.win-mac .mb{display:inline-block;background:#fff;box-shadow:0 0 0 .5px rgba(0,0,0,.3),0 1px 1px rgba(0,0,0,.1);border-radius:6px;padding:3px 12px;font-size:13px}
.win-mac .mb.def{background:#0a6cdf;color:#fff;box-shadow:none}
.win-mac .list{width:100%;border-collapse:collapse;background:#fff;border-radius:8px;overflow:hidden;box-shadow:0 0 0 1px #d2d2d7}
.win-mac .list th{text-align:left;font-weight:500;color:#6e6e73;padding:6px 10px;border-bottom:1px solid #e5e5ea;font-size:12px}
.win-mac .list td{padding:8px 10px;border-bottom:1px solid #f0f0f3}
.win-mac .foot{margin-top:14px}
.win-mac .qr{width:84px;height:84px;margin-top:8px;background:#fff;box-shadow:0 0 0 1px #d2d2d7;background-image:linear-gradient(90deg,#1d1d1f 50%,transparent 50%),linear-gradient(#1d1d1f 50%,transparent 50%);background-size:14px 14px;opacity:.85}
.win-mac .about>svg{vertical-align:top;margin-right:16px;display:inline-block}
.win-mac .about>div{display:inline-block;vertical-align:top;width:430px}
.win-mac .an{font-size:20px;font-weight:700}
.win-mac .about p{margin:8px 0}
.win-mac .step{margin:0 0 10px}
.win-mac .step .mark{display:inline-block;width:20px;height:20px;border-radius:10px;text-align:center;line-height:20px;color:#fff;background:#28a745;margin-right:10px;vertical-align:top;font-size:12px}
.win-mac .step.todo .mark{background:#fff;box-shadow:inset 0 0 0 1.5px #b0b0b5}
.win-mac .step>div{display:inline-block;width:500px}
.icons .cell{margin-right:34px}
@keyframes pulse{0%,100%{opacity:.25}50%{opacity:1}}
@media (prefers-reduced-motion:reduce){.B .dots span{animation:none;opacity:1}}
"""

JS = r"""
// ES5 apenas.
(function () {
  var zoomed = null;
  window.zoom = function (el) {
    if (zoomed) { return; }
    var holder = document.createElement('div');
    holder.className = 'zoomed';
    holder.appendChild(el.firstElementChild.cloneNode(true));
    holder.onclick = function () { document.body.removeChild(holder); document.body.className = ''; zoomed = null; };
    document.body.appendChild(holder);
    document.body.className = 'has-zoom';
    zoomed = holder;
  };
  // modo iPad: ?s=<estado>&o=l|p mostra só essa tela em tamanho real.
  var q = window.location.search, m = /[?&]s=([a-z\-]+)/.exec(q), o = /[?&]o=p/.test(q) ? 'p' : 'l';
  if (!m) { return; }
  var src = document.getElementById('scr-' + m[1] + '-' + o);
  if (!src) { return; }
  var el = src.cloneNode(true);
  el.removeAttribute('id');
  document.body.className = 'solo';
  document.body.appendChild(el);
  // na transmissão, tocar alterna o painel (como no produto)
  if (m[1] === 'transmitindo' || m[1] === 'transmitindo-painel') {
    var on = document.getElementById('scr-transmitindo-painel-' + o).cloneNode(true);
    var off = document.getElementById('scr-transmitindo-' + o).cloneNode(true);
    on.removeAttribute('id'); off.removeAttribute('id');
    var cur = el;
    var timer = null;
    var swap = function (next) { document.body.replaceChild(next, cur); cur = next; };
    var tap = function () {
      if (cur === on) { swap(off); if (timer) { clearTimeout(timer); } return; }
      swap(on);
      if (timer) { clearTimeout(timer); }
      timer = setTimeout(function () { if (cur === on) { swap(off); } }, 3000);
    };
    on.onclick = tap; off.onclick = tap; el.onclick = tap;
  }
}());
"""


def build():
    st = states()
    order = [s[0] for s in st[:11]] + ["transmitindo", "transmitindo-painel"] + [s[0] for s in st[11:]] + ["abertura"]
    titles = {s[0]: s[1] for s in st}
    titles.update({"transmitindo": "Transmitindo (painel oculto)",
                   "transmitindo-painel": "Transmitindo: painel após um toque (some em 3 s)",
                   "abertura": "Tela de abertura (apple-touch-startup-image)"})

    # fontes escondidas usadas pelo modo iPad
    hidden = "".join(
        '<div style="display:none">' +
        ipad_screen(sid, o).replace('<div class="screen', f'<div id="scr-{sid}-{o}" class="screen', 1) +
        '</div>'
        for sid in order for o in ("l", "p"))

    def grid(o):
        cells = []
        for sid in order:
            cells.append(
                f'<figure class="cell"><div class="thumb{" p" if o == "p" else ""}" onclick="zoom(this)">'
                f'{ipad_screen(sid, o)}</div><figcaption>{esc(titles[sid])} · '
                f'<a href="?s={sid}&amp;o={o}">abrir no iPad</a></figcaption></figure>')
        return "".join(cells)

    # tokens
    pairs = [("Texto no papel", T["ink"], T["paper"]), ("Legenda no papel", T["cap"], T["paper"]),
             ("Botão (branco no laranja)", "#FFFFFF", T["string"]), ("Erro no papel", "#9A2A0A", T["paper"]),
             ("OK no papel", T["ok"], T["paper"]), ("Papel no fundo", T["paper"], T["bg"]),
             ("Rodapé no fundo", T["onbg2"], T["bg"]), ("Traço tracejado no papel (decorativo)", T["rule"], T["paper"])]
    rows = "".join(
        f'<tr><td>{esc(n)}</td><td><span class="sw" style="background:{a}"></span>{a}</td>'
        f'<td><span class="sw" style="background:{b}"></span>{b}</td>'
        f'<td class="{"pass" if ratio(a, b) >= 4.5 or "decorativo" in n else "fail"}">{ratio(a, b):.1f}:1</td></tr>'
        for n, a, b in pairs)
    tokens = (f'<table class="tk"><tr><th>Par</th><th>Frente</th><th>Fundo</th><th>Contraste</th></tr>{rows}</table>'
              '<table class="tk"><tr><th>Tipografia</th><th></th></tr>'
              '<tr><td>Título</td><td>San Francisco 40/44 · 800 (retrato 36)</td></tr>'
              '<tr><td>Texto</td><td>San Francisco 20/29 · 400 (mínimo 17)</td></tr>'
              '<tr><td>Valor</td><td>San Francisco 21 · 600 · números tabulares</td></tr>'
              '<tr><td>Legenda</td><td>Menlo 14 · maiúsculas · espaçamento 1,6</td></tr>'
              '<tr><td>Código</td><td>Menlo 40 · 700</td></tr></table>'
              '<table class="tk"><tr><th>Medidas</th><th></th></tr>'
              '<tr><td>Espaços</td><td>4 · 8 · 12 · 14 · 22 · 28 · 44 · 64</td></tr>'
              '<tr><td>Raios</td><td>botão 10 · etiqueta 14 · ícone iOS automático</td></tr>'
              '<tr><td>Alvo de toque</td><td>≥ 44 × 44 pt</td></tr>'
              '<tr><td>Movimento</td><td>pontos 1,2 s (desligados com “reduzir movimento”) · painel some em 3 s · sem transições de página</td></tr></table>')

    glyph_row = "".join(
        f'<span><span class="chip">{glyph(k)}</span><span class="chip dark">{glyph(k, color="#f2f2f4")}</span>{esc(n)}</span>'
        for k, n in [("idle", "pronto"), ("ask", "pedido de acesso"), ("busy", "conectando"),
                     ("live", "transmitindo"), ("warn", "atenção"), ("offline", "sem rede")])

    menus = "".join(
        f'<figure class="cell" style="margin-right:0"><figcaption style="margin:0 0 6px">{esc(n)}</figcaption>{menu(k)}</figure>'
        for k, n in [("aguardando", "Pronto"), ("pin", "Após “Parear novo iPad…”"), ("pedido", "Pedido de pareamento"),
                     ("conectando", "Conectando"), ("transmitindo", "Transmitindo"), ("permissao", "Sem permissão"),
                     ("dummy", "Monitor ausente"), ("semrede", "Sem rede"), ("certificado", "Certificado vencendo"),
                     ("erro", "Erro ao iniciar")])

    page = f"""<!DOCTYPE html>
<html lang="pt-BR"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="apple-mobile-web-app-capable" content="yes">
<title>Tagpane · protótipo (rodada 2)</title>
<!-- Gerado por design/build_prototipo.py. Não edite à mão. -->
<style>{CSS}</style></head>
<body>
<div class="board">
<header><h1>Tagpane · protótipo, rodada 2 (direção B · Etiqueta)</h1>
<p>Todos os estados do iPad em paisagem e retrato, o menu do Mac em cada estado, as Preferências, os Primeiros passos, os ícones e os tokens. Toque numa tela para ampliar ou use “abrir no iPad” para vê-la sozinha em tamanho real. Na transmissão, tocar mostra e esconde o painel, como no app.</p></header>

<section class="sec"><h2>Ícones</h2><p class="why">A etiqueta com furo e barbante, e dentro dela uma tela. Na barra de menus, o símbolo é monocromático (o macOS pinta conforme o tema claro ou escuro) e muda de forma em cada estado, sem depender de cor.</p>
<div class="icons">
<figure class="cell">{icon_mac(256)}<figcaption>App no Mac · 256 pt</figcaption></figure>
<figure class="cell">{icon_mac(64)}<figcaption>64 pt</figcaption></figure>
<figure class="cell">{icon_mac(32)}<figcaption>32 pt</figcaption></figure>
<figure class="cell"><span style="display:inline-block;border-radius:34px;overflow:hidden">{icon_ios(152)}</span><figcaption>Tela de início · 152 pt</figcaption></figure>
<figure class="cell"><span style="display:inline-block;border-radius:17px;overflow:hidden">{icon_ios(76)}</span><figcaption>Tamanho real no iPad mini · 76 pt</figcaption></figure>
</div>
<div class="glyphs">{glyph_row}</div></section>

<section class="sec"><h2>iPad · paisagem (1024 × 768)</h2><p class="why">A etiqueta concentra a informação; o fundo escuro não compete com o monitor. Laranja só onde há ação. Todo estado tem texto e forma, nunca só cor.</p>{grid("l")}</section>
<section class="sec"><h2>iPad · retrato (768 × 1024)</h2><p class="why">Em pé, a etiqueta fica pendurada pelo barbante, com os cantos de cima chanfrados, como uma etiqueta de roupa.</p>{grid("p")}</section>

<section class="sec"><h2>Mac · menu em cada estado</h2><p class="why">Menu nativo, sem tema próprio. A primeira linha diz o estado; a ação principal vem logo abaixo.</p>{menus}</section>

<section class="sec"><h2>Mac · Preferências e Primeiros passos</h2><p class="why">Janela nativa com abas, no padrão do macOS. Os Primeiros passos abrem na primeira execução ou quando falta algo essencial.</p>
{prefs("geral")}{prefs("aparelhos")}{prefs("rede")}{prefs("sobre")}{primeiros_passos()}</section>

<section class="sec"><h2>Tokens</h2><p class="why">Viram o <code>tokens.css</code> do receptor na M5. Contraste mínimo de 4,5:1 para texto (WCAG AA).</p>{tokens}</section>
</div>
<div class="hint-z">Toque para fechar</div>
{hidden}
<script>{JS}</script>
</body></html>"""
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(page)
    bad = [n for n, a, b in pairs if ratio(a, b) < 4.5 and "decorativo" not in n]
    print(OUT, "contrastes abaixo de 4,5:", bad or "nenhum")


if __name__ == "__main__":
    build()
