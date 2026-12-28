#!/bin/bash
# smoke-score-medals.js.sh — QUANDO o placar ao vivo mostra MEDALHA (web/contest/score/score.js `medalFn`, 15/12/2026),
# com o código REAL (medalFn + medalOf do reveal-model.js) no node. A medalha só aparece no placar FINAL (o servidor diz:
# /contest/medals `final`), com números do telão, no modo ICPC, na classificação OFICIAL (o padrão, `geral` ou
# `oficial`; placar paralelo de coorte tem outra classificação) e nunca para o .diretor (a posição dele é a do recorte)
# nem com o placar congelado na tela. E segue a posição OFICIAL do time (t.place), com filtro ou sem.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
D="$ROOT/web/contest/score"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
JSRUN="$(dirname "$(readlink -f "$0")")/js-run"
command -v node >/dev/null 2>&1 || { echo "score-medals: node ausente — pulando"; exit 0; }
grep -q '^function medalFn(' "$D/score.js" || { echo "score-medals: medalFn sumiu do score.js" >&2; exit 1; }
{ cat <<'JS'
let MEDALS = null, medalsFinal = false, frozenView = false, ROLE = '', cohortView = '';
JS
  sed -n '/^export function medalOf(/,/^}/p' "$D/reveal-model.js" | sed 's/^export //'
  sed -n '/^function medalFn(/,/^}/p' "$D/score.js"
  cat <<'JS'
const out = [];
const ok = (k, c) => out.push(k + '=' + (c ? 1 : 0));
const icpc = { mode: 'icpc' };
const team = (place, total) => ({ place, total });
// o estado da página: o caso feliz (final, números, ICPC aberto, time comum, visão padrão) com `o` por cima
const set = (o) => {
  const v = Object.assign({ MEDALS: { ouro: 1, prata: 2, bronze: 4 }, medalsFinal: true, frozenView: false, ROLE: '', cohortView: '' }, o);
  ({ MEDALS, medalsFinal, frozenView, ROLE, cohortView } = v);
};
set({});
let f = medalFn(icpc);
ok('final_on', typeof f === 'function');
ok('gold', f && f(team(1, 9)) === 'ouro');
ok('silver', f && f(team(2, 7)) === 'prata');
ok('bronze_tie', f && f(team(4, 7)) === 'bronze' && f(team(3, 7)) === 'bronze');
ok('fifth_none', f && f(team(5, 7)) === null);
ok('zero_solved_none', f && f(team(1, 0)) === null);
ok('guest_none', f && f(team(null, 9)) === null);
set({ medalsFinal: false }); ok('not_final_off', medalFn(icpc) === null);
set({ MEDALS: null }); ok('no_numbers_off', medalFn(icpc) === null);
set({ frozenView: true }); ok('frozen_off', medalFn(icpc) === null);
set({ ROLE: 'diretor' }); ok('diretor_off', medalFn(icpc) === null);
set({}); ok('obi_off', medalFn({ mode: 'obi' }) === null);
set({ cohortView: 'individuais' }); ok('cohort_off', medalFn(icpc) === null);
set({ cohortView: 'geral' }); ok('geral_on', typeof medalFn(icpc) === 'function');
set({ cohortView: 'oficial' }); ok('oficial_on', typeof medalFn(icpc) === 'function');
print(out.join(' '));
JS
} > "$T/t.js"
out="$("$JSRUN" "$T/t.js" 2>&1)" || { echo "$out" >&2; echo "score-medals: o JS falhou"; exit 1; }
PASS=0; FAIL=0
for k in final_on gold silver bronze_tie fifth_none zero_solved_none guest_none not_final_off no_numbers_off frozen_off \
         diretor_off obi_off cohort_off geral_on oficial_on; do
  if grep -qw "$k=1" <<<"$out"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FALHOU: $k ($out)" >&2; fi
done
echo "score-medals: $PASS ok, $FAIL falhas"
(( FAIL == 0 ))
