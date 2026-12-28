# lib/workroot.sh — MOJ_WORKROOT: a RAIZ do workspace, o diretório que contém cdmoj/, mojtools/, contests/,
# run/ e moj-problems/. Sai da posição DESTE arquivo (<raiz>/cdmoj/server/api/v1/lib/), nunca de um caminho
# escrito no código: o checkout pode morar em qualquer lugar (dev, host de produção, worktree), e o padrão de
# CONTESTSDIR/RUNDIR/MOJ_PROBLEMS_DIR/MOJTOOLS_DIR acompanha. O ambiente vence, como nas outras variáveis
# (é o mesmo nome que os instaladores server/bin/install-*.sh usam).
#
# Quem usa $MOJ_WORKROOT carrega este arquivo com a guarda de uma linha (handlers não precisam: o common.sh já
# carregou). Exportado para os filhos não refazerem a conta. Teste: server/test/smoke-workroot.sh.
if [[ -z "${MOJ_WORKROOT:-}" ]]; then
  if [[ "${BASH_SOURCE[0]}" == /* && "${BASH_SOURCE[0]}" != *"/./"* && "${BASH_SOURCE[0]}" != *"/../"* ]]; then
    MOJ_WORKROOT="${BASH_SOURCE[0]%/*/*/*/*/*/*}"      # caminho canônico: sem processo (é o da API)
  else
    MOJ_WORKROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
  fi
fi
export MOJ_WORKROOT
