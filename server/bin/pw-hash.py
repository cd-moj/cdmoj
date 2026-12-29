#!/usr/bin/python3 -I
"""pw-hash.py — a senha do Treino Livre como hash (scrypt com sal e o segredo do servidor). Chamado pela lib/pwhash.sh.

  hash      senha no stdin  -> $scrypt$ln=15,r=8,p=1,k=<id>$<sal b64>$<hash b64>
  lines     o base64 de uma senha por linha -> um hash por linha, na mesma ordem (lote; varias ao mesmo tempo)
  verify    1a linha = o texto guardado; o resto do stdin = a senha  -> sai 0 (confere) ou 10 (nao confere)
  check     uma conta por linha, "<texto guardado> <base64 da senha>" -> "ok" ou "nao" por linha (a conferencia da conversao)
  init      cria o segredo do servidor (nunca sobrescreve um que existe)

A senha chega SEMPRE pelo stdin: argumento de processo aparece na lista de processos da maquina.
O segredo (PASSWORD_PEPPER_FILE, uma linha "<id>:<64 hex>" por chave, a ultima e a que grava) mora FORA da pasta das
contas: a copia das contas, sozinha, nao serve para testar senha nenhuma. Perder o segredo invalida todas as senhas.
QUALQUER outra saida = nao houve resposta (segredo ausente, texto fora do formato, falta de memoria): nunca "senha errada".
So se confere hash com o custo que nos gravamos (COSTS): o texto guardado nao escolhe quanto a maquina trabalha.
"""
import base64
import concurrent.futures
import hashlib
import hmac
import os
import re
import sys

LN, R, P = 15, 8, 1
COSTS = {(15, 8, 1)}          # custo novo: entra aqui, e o antigo fica enquanto houver conta com ele
NO_MATCH = 10
FMT = re.compile(r"\$scrypt\$ln=([0-9]{1,2}),r=([0-9]{1,2}),p=([0-9]{1,2}),k=([A-Za-z0-9]{1,16})"
                 r"\$([A-Za-z0-9+/]{22}==)\$([A-Za-z0-9+/]{43}=)")


def die(msg):
    sys.stderr.write("pw-hash: " + msg + "\n")
    sys.exit(3)


def keyfile():
    f = os.environ.get("PASSWORD_PEPPER_FILE", "")
    if not f:
        die("PASSWORD_PEPPER_FILE vazio")
    return f


def keys():
    out = {}
    last = None
    try:
        with open(keyfile(), encoding="ascii") as fh:
            for line in fh:
                m = re.fullmatch(r"([A-Za-z0-9]{1,16}):([0-9a-f]{64})", line.strip())
                if m:
                    out[m.group(1)] = bytes.fromhex(m.group(2))
                    last = m.group(1)
    except (OSError, UnicodeError) as e:
        die("segredo ilegivel: " + type(e).__name__)
    if last is None:
        die("segredo vazio ou fora do formato")
    return out, last


def derive(secret, pw, salt, ln, r, p):
    pre = hmac.new(secret, pw, hashlib.sha256).digest()
    return hashlib.scrypt(pre, salt=salt, n=1 << ln, r=r, p=p, dklen=32, maxmem=(256 << ln) * r * p + (1 << 20))


def encode(ks, kid, pw):
    salt = os.urandom(16)
    dk = derive(ks[kid], pw, salt, LN, R, P)
    return "$scrypt$ln=%d,r=%d,p=%d,k=%s$%s$%s" % (LN, R, P, kid, base64.b64encode(salt).decode(),
                                                   base64.b64encode(dk).decode())


def split_stored(text):
    m = FMT.fullmatch(text)
    if not m:
        die("texto guardado fora do formato")
    cost = (int(m.group(1)), int(m.group(2)), int(m.group(3)))
    if cost not in COSTS:
        die("custo que nao e nosso")
    return cost, m.group(4), base64.b64decode(m.group(5)), base64.b64decode(m.group(6))


def matches(ks, text, pw):
    cost, kid, salt, want = split_stored(text)
    if kid not in ks:
        die("chave desconhecida: " + kid)
    return hmac.compare_digest(derive(ks[kid], pw, salt, *cost), want)


def pool():
    # o scrypt solta o GIL: threads bastam. Teto de 8 para o lote nao tomar a maquina das outras rotas
    return concurrent.futures.ThreadPoolExecutor(max(1, min(8, (os.cpu_count() or 2) // 2)))


def main():
    cmd = sys.argv[1] if len(sys.argv) == 2 else ""
    if cmd == "init":
        old = os.umask(0o077)
        try:
            fd = os.open(keyfile(), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            keys()
            return 0
        except OSError as e:
            die("nao criei o segredo: " + type(e).__name__)
        os.umask(old)
        with os.fdopen(fd, "w", encoding="ascii") as fh:
            fh.write("a1:" + os.urandom(32).hex() + "\n")
            fh.flush()
            os.fsync(fh.fileno())
        return 0
    if cmd == "lines":
        try:
            pws = [base64.b64decode(x.strip(), validate=True) for x in sys.stdin.buffer]
        except ValueError:
            die("linha que nao e base64")
        if not all(pws):
            die("senha vazia no lote")
        ks, kid = keys()
        with pool() as ex:
            for h in ex.map(lambda pw: encode(ks, kid, pw), pws):
                print(h)
        return 0
    if cmd == "check":
        ks, _ = keys()
        rows = [x.split() for x in sys.stdin.read().splitlines()]
        with pool() as ex:
            for ok in ex.map(lambda r: len(r) == 2 and matches(ks, r[0], base64.b64decode(r[1])), rows):
                print("ok" if ok else "nao")
        return 0
    data = sys.stdin.buffer.read()
    if cmd == "hash":
        if not data:
            die("senha vazia")
        ks, kid = keys()
        print(encode(ks, kid, data))
        return 0
    if cmd == "verify":
        stored, sep, pw = data.partition(b"\n")
        if not sep:
            die("falta a senha")
        text = stored.decode("ascii", "replace")
        split_stored(text)
        return 0 if matches(keys()[0], text, pw) else NO_MATCH
    die("uso: pw-hash.py hash|lines|verify|check|init")


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:                # falta de memoria, entrada partida: sem resposta, com o nome do erro e sem o valor
        die("falhou: " + type(e).__name__)
