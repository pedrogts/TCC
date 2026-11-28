#!/usr/bin/env bash
# =============================================================
# Bateria de testes — radix_paralelo_v3.py (versão Python)
#
# Mesma filosofia da bateria do C (testes_radix_v3.sh):
#   - oráculo independente: GNU sort
#   - testes negativos: cada caminho de erro deve terminar com o
#     código certo, mensagem clara e sem arquivo de saída
#   - nada é alterado no código testado
#
# Coloque na mesma pasta:
#   radix_paralelo_v3.py   (o programa)
#   benchmark_radix_par_v5.sh  (opcional: habilita T8)
#
# Uso:
#   ./testes_radix_py.sh
#   PROGRAMA_PY=/caminho/radix_paralelo_v3.py ./testes_radix_py.sh
#   GRANDE=1 ARQ_GRANDES=~/Downloads/PUC_TCC_2/arquivos_teste ./testes_radix_py.sh
#
# Grupos:
#   T0 sintaxe e inicialização
#   T1 corretude contra o GNU sort (distribuições x tamanhos x processos)
#   T2 número de processos
#   T3 validação de argumentos
#   T4 validação do arquivo de entrada
#   T5 escrita da saída
#   T6 métricas de tempo
#   T7 benchmark v5 (compatibilidade e validação)
#   T8 (GRANDE=1) entrada real de 10M
#   T9 desempenho (informativo): ns por elemento e extrapolação
#
# Códigos esperados (mesma convenção do C):
#   0 ok | 1 argumentos | 2 entrada | 3 recursos | 4 verificação | 5 escrita
# =============================================================
set -uo pipefail
export LC_ALL=C

AQUI="$(cd "$(dirname "$0")" && pwd)"
PROGRAMA_PY="${PROGRAMA_PY:-$AQUI/radix_paralelo_v3.py}"
BENCH="${BENCH:-$AQUI/benchmark_radix_par_v5.sh}"
GRANDE="${GRANDE:-0}"
ARQ_GRANDES="${ARQ_GRANDES:-$HOME/Downloads/PUC_TCC_2/arquivos_teste}"
RELATORIO="$AQUI/relatorio_testes_py_$(date +%Y%m%d_%H%M%S).txt"

[ -f "$PROGRAMA_PY" ] || { echo "Erro: $PROGRAMA_PY não encontrado"; exit 1; }
command -v python3 >/dev/null || { echo "Erro: python3 não encontrado"; exit 1; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0; SKIP=0; NPROC="$(nproc)"
PY=(python3 "$PROGRAMA_PY")

log()   { echo "$*" | tee -a "$RELATORIO"; }
ok()    { PASS=$((PASS+1)); log "  [OK]    $1"; }
falha() { FAIL=$((FAIL+1)); log "  [FALHA] $1"; [ -n "${2:-}" ] && log "          $2"; }
pula()  { SKIP=$((SKIP+1)); log "  [PULA]  $1"; }
grupo() { log ""; log "== $1 =="; }
verifica() { local d=$1; shift; if "$@"; then ok "$d"; else falha "$d" "${DETALHE:-}"; fi; DETALHE=""; }
DETALHE=""
valor() { sed -n "s/^$1=//p" "$2" | head -1; }
executa() { "$@" 2> "$T/err"; RC=$?; }

# oráculo: GNU sort (no Ubuntu 26.04 o 'sort' padrão é o uutils)
if [ -z "${SORT_BIN:-}" ]; then
    SORT_BIN=sort
    for c in gnusort gsort sort; do
        command -v "$c" >/dev/null && "$c" --version 2>/dev/null | head -1 | grep -q GNU && { SORT_BIN=$c; break; }
    done
fi
SORT_OPTS=(); "$SORT_BIN" --version 2>/dev/null | head -1 | grep -q GNU && SORT_OPTS=(-S 25%)

gerar() {   # <dist> <n> <seed> <arquivo>
    awk -v n="$2" -v s="$3" -v d="$1" 'BEGIN {
        srand(s)
        split("0 1 9 10 99 100 999999999 1000000000 2147483646 2147483647", L, " ")
        for (i = 0; i < n; i++) {
            if      (d == "unif9")   v = 1 + int(rand() * 999999999)
            else if (d == "intmax")  v = (i == 0) ? 2147483647 : int(rand() * 2147483647)
            else if (d == "iguais")  v = 424242
            else if (d == "zeros")   v = 0
            else if (d == "cresc")   v = i
            else if (d == "decresc") v = n - i
            else if (d == "poucos")  v = int(rand() * 10)
            else if (d == "limites") v = L[1 + int(rand() * 10)]
            printf "%d\n", v
        }
    }' > "$4"
}
confere() { head -n "$3" "$1" | "$SORT_BIN" -n | cmp -s - "$2"; }
sem_traceback() { ! grep -q "Traceback (most recent call last)" "$T/err"; }

log "Bateria de testes — versão Python — $(date -Iseconds)"
log "Máquina: $(uname -srm), $NPROC CPUs lógicas"
log "Python: $(python3 -V 2>&1)"
log "Programa: $PROGRAMA_PY"
log "Oráculo (sort): $SORT_BIN — $("$SORT_BIN" --version 2>/dev/null | head -1)"

# =============================================================
grupo "T0 — Sintaxe e inicialização"
verifica "compila sem erro de sintaxe (py_compile)" python3 -m py_compile "$PROGRAMA_PY"
gerar unif9 1000 1 "$T/in.txt"
executa "${PY[@]}" "$T/in.txt" "$T/out.txt" 1000 2
DETALHE="rc=$RC: $(head -2 "$T/err" | tr '\n' ' ')"
verifica "execução básica (1000 números, 2 processos) termina com código 0" [ "$RC" -eq 0 ]
verifica "imprime VERIFICACAO=OK" [ "$(valor VERIFICACAO "$T/err")" = "OK" ]

# =============================================================
grupo "T1 — Corretude contra GNU sort"
DISTS="unif9 intmax iguais zeros cresc decresc poucos limites"
TAMS="1 2 3 7 10 100 1000 20000"
THS="1 2 3 4 8"
total=0; erros=0; primeiro=""
for d in $DISTS; do
    for n in $TAMS; do
        gerar "$d" "$n" "$n" "$T/in.txt"
        head -n "$n" "$T/in.txt" | "$SORT_BIN" -n > "$T/ref.txt"
        for th in $THS; do
            total=$((total+1))
            rm -f "$T/out.txt"
            "${PY[@]}" "$T/in.txt" "$T/out.txt" "$n" "$th" 2> "$T/err"; rc=$?
            if [ $rc -ne 0 ] || ! cmp -s "$T/ref.txt" "$T/out.txt"; then
                erros=$((erros+1)); [ -z "$primeiro" ] && primeiro="dist=$d n=$n p=$th rc=$rc"
            fi
        done
    done
done
DETALHE="primeiro erro: $primeiro"
verifica "$total combinações (8 distribuições x 8 tamanhos x 5 processos) idênticas ao sort -n" [ "$erros" -eq 0 ]

gerar unif9 20000 3 "$T/in.txt"
"${PY[@]}" "$T/in.txt" "$T/o1.txt" 20000 1 2>/dev/null
iguais=1
for th in 2 3 5 8; do
    "${PY[@]}" "$T/in.txt" "$T/o2.txt" 20000 "$th" 2>/dev/null
    cmp -s "$T/o1.txt" "$T/o2.txt" || iguais=0
done
verifica "determinismo: saída idêntica para 1, 2, 3, 5 e 8 processos" [ $iguais -eq 1 ]

# =============================================================
grupo "T2 — Número de processos"
gerar unif9 5000 11 "$T/in.txt"
errs=0
for th in 1 2 3 4 8 16; do
    "${PY[@]}" "$T/in.txt" "$T/out.txt" 5000 "$th" 2> "$T/err"
    [ "$(valor N_THREADS "$T/err")" = "$th" ] || errs=$((errs+1))
done
verifica "N_THREADS informado = pedido (1,2,3,4,8,16)" [ $errs -eq 0 ]

gerar unif9 3 1 "$T/in3.txt"
executa "${PY[@]}" "$T/in3.txt" "$T/out.txt" 3 8
verifica "n (3) menor que o nº de processos (8)" bash -c "[ $RC -eq 0 ] && cmp -s <(sort -n '$T/in3.txt') '$T/out.txt'"

rm -f "$T/out.txt"
executa "${PY[@]}" "$T/in.txt" "$T/out.txt" 5000 0
DETALHE="rc=$RC: $(tail -1 "$T/err")"
verifica "processos=0 -> código 1 (argumento inválido)" [ "$RC" -eq 1 ]
verifica "processos=0 -> mensagem de erro, sem traceback" sem_traceback

# =============================================================
grupo "T3 — Argumentos"
gerar unif9 100 1 "$T/in.txt"
casos=(
  "sem argumentos|"
  "só 2 argumentos|$T/in.txt $T/out.txt"
  "quantidade '1e6'|$T/in.txt $T/out.txt 1e6"
  "quantidade 'abc'|$T/in.txt $T/out.txt abc"
  "quantidade '0'|$T/in.txt $T/out.txt 0"
  "quantidade '-5'|$T/in.txt $T/out.txt -5"
  "argumentos demais|$T/in.txt $T/out.txt 100 2 extra"
)
for c in "${casos[@]}"; do
    desc="${c%%|*}"; args="${c#*|}"
    rm -f "$T/out.txt"
    # shellcheck disable=SC2086
    "${PY[@]}" $args 2> "$T/err"; RC=$?
    DETALHE="rc=$RC: $(tail -1 "$T/err")"
    verifica "$desc -> código 1" [ $RC -eq 1 ]
    verifica "$desc -> sem traceback" sem_traceback
done

# =============================================================
grupo "T4 — Arquivo de entrada"
entrada_erro() {   # <descrição> <conteúdo> <quantidade> <código esperado>
    printf "$2" > "$T/e.txt"; rm -f "$T/out.txt"
    executa "${PY[@]}" "$T/e.txt" "$T/out.txt" "$3" 2
    DETALHE="rc=$RC (esperado $4): $(tail -1 "$T/err")"
    verifica "$1 -> código $4" [ "$RC" -eq "$4" ]
    verifica "$1 -> sem arquivo de saída" [ ! -e "$T/out.txt" ]
}
executa "${PY[@]}" "$T/nao_existe.txt" "$T/out.txt" 10 2
DETALHE="rc=$RC"
verifica "arquivo inexistente -> código 2" [ "$RC" -eq 2 ]
entrada_erro "arquivo vazio"               ""                  1 2
entrada_erro "menos números que o pedido"  "5\n3\n1\n"        10 2
entrada_erro "separado por vírgulas"       "10,3,7\n"          3 2
entrada_erro "linha de cabeçalho"          "# numeros\n10\n3\n" 2 2
entrada_erro "número negativo"             "5\n-3\n10\n"       3 2
entrada_erro "valor > INT_MAX"             "1\n2147483648\n"   2 2

printf "30\r\n10\r\n20\r\n" > "$T/e.txt"
executa "${PY[@]}" "$T/e.txt" "$T/out.txt" 3 2
verifica "finais de linha CRLF aceitos" bash -c "[ $RC -eq 0 ] && [ \"\$(tr '\n' ' ' < '$T/out.txt')\" = '10 20 30 ' ]"
printf "30 10\t20\n\n  5" > "$T/e.txt"
executa "${PY[@]}" "$T/e.txt" "$T/out.txt" 4 2
verifica "espaços, tabs, linhas vazias e sem \\n final aceitos" bash -c "[ $RC -eq 0 ] && [ \"\$(tr '\n' ' ' < '$T/out.txt')\" = '5 10 20 30 ' ]"
gerar unif9 1000 5 "$T/in.txt"
executa "${PY[@]}" "$T/in.txt" "$T/out.txt" 600 2
verifica "arquivo com mais números: lê os 600 primeiros e ordena" \
    bash -c "[ $RC -eq 0 ] && [ \$(wc -l < '$T/out.txt') -eq 600 ]"
confere "$T/in.txt" "$T/out.txt" 600 || falha "prefixo de 600: saída incorreta"

# =============================================================
grupo "T5 — Escrita da saída"
gerar unif9 20000 9 "$T/in.txt"
executa "${PY[@]}" "$T/in.txt" "$T/sem_pasta/out.txt" 20000 2
DETALHE="rc=$RC: $(tail -1 "$T/err")"
verifica "pasta de saída inexistente -> código 5" [ "$RC" -eq 5 ]

# disco cheio: o RawArray aloca a memória compartilhada por um arquivo
# temporário, então o limite precisa ficar ACIMA do tamanho dos vetores
# (50000 x 4 B = 200 KB) e ABAIXO do tamanho da saída (~490 KB)
gerar unif9 50000 9 "$T/in50k.txt"
echo "ANTIGO" > "$T/out.txt"
( ulimit -f 300; trap '' XFSZ; exec "${PY[@]}" "$T/in50k.txt" "$T/out.txt" 50000 2 ) 2> "$T/err"; RC=$?
DETALHE="rc=$RC: $(tail -1 "$T/err")"
verifica "disco cheio (ulimit -f) -> código 5" [ "$RC" -eq 5 ]
verifica "disco cheio: arquivo anterior preservado" [ "$(cat "$T/out.txt")" = "ANTIGO" ]
verifica "disco cheio: nenhum .tmp deixado para trás" [ ! -e "$T/out.txt.tmp" ]

mkfifo "$T/saida_fifo"
( "${PY[@]}" "$T/in.txt" "$T/saida_fifo" 20000 2 2>/dev/null & sleep 3; kill %1 2>/dev/null ) >/dev/null 2>&1
DETALHE="o programa apagou o arquivo especial e o substituiu por um arquivo comum"
verifica "destino que não é arquivo regular é preservado (não apagado)" [ -p "$T/saida_fifo" ]
rm -f "$T/saida_fifo"

executa "${PY[@]}" "$T/in.txt" "$T/out.txt" 20000 2
verifica "saída completa (20000 linhas) e sem .tmp" \
    bash -c "[ $RC -eq 0 ] && [ \$(wc -l < '$T/out.txt') -eq 20000 ] && [ ! -e '$T/out.txt.tmp' ]"

# =============================================================
grupo "T6 — Métricas de tempo"
gerar unif9 20000 13 "$T/in.txt"
executa "${PY[@]}" "$T/in.txt" "$T/out.txt" 20000 2
faltando=""
for k in VERSAO N_THREADS N_PASSADAS TEMPO_LEITURA_S TEMPO_SORT_S TEMPO_VERIFICACAO_S TEMPO_ESCRITA_S TEMPO_DECORRIDO_S VERIFICACAO; do
    [ -n "$(valor $k "$T/err")" ] || faltando="$faltando $k"
done
DETALHE="faltando:$faltando"
verifica "todas as métricas do formato CHAVE=valor presentes" [ -z "$faltando" ]
coerente=$(awk -v l="$(valor TEMPO_LEITURA_S "$T/err")" -v s="$(valor TEMPO_SORT_S "$T/err")" \
               -v v="$(valor TEMPO_VERIFICACAO_S "$T/err")" -v e="$(valor TEMPO_ESCRITA_S "$T/err")" \
               -v d="$(valor TEMPO_DECORRIDO_S "$T/err")" \
               'BEGIN { print (l > 0 && s > 0 && v >= 0 && e > 0 && l+s+v+e <= d) ? 1 : 0 }')
verifica "tempos positivos e leitura+sort+verificação+escrita <= decorrido" [ "$coerente" = 1 ]
passadas_ok=1
for par in "unif9 9" "intmax 10" "poucos 1"; do
    set -- $par
    gerar "$1" 500 1 "$T/p.txt"
    "${PY[@]}" "$T/p.txt" "$T/out.txt" 500 2 2> "$T/err"
    [ "$(valor N_PASSADAS "$T/err")" = "$2" ] || { passadas_ok=0; DETALHE="$1: esperado $2, obtido $(valor N_PASSADAS "$T/err")"; }
done
verifica "N_PASSADAS = nº de dígitos do máximo (9, 10, 1)" [ $passadas_ok -eq 1 ]

# =============================================================
grupo "T7 — Benchmark v5"
if [ -f "$BENCH" ]; then
    B="$T/bench"; mkdir -p "$B/arquivos_teste"
    cp "$PROGRAMA_PY" "$B/radix_py.py"; chmod +x "$B/radix_py.py"
    gerar unif9 100000 42 "$B/arquivos_teste/radix_geral_100k.txt"
    BASE_DIR="$B" PROGRAMA=./radix_py.py TAMANHOS="100000" THREADS="1 2" REPETICOES=2 \
        AQUECIMENTO=1 ENERGIA=0 bash "$BENCH" > "$T/bench.out" 2>&1; RC=$?
    CSV=$(ls "$B"/metricas_radix_par_v5_*.csv 2>/dev/null | head -1)
    DETALHE="rc=$RC; $(grep -m1 ERRO "$T/bench.out")"
    verifica "benchmark v5 roda o programa Python e valida todas as execuções" [ $RC -eq 0 ]
    if [ -n "$CSV" ]; then
        verifica "CSV com 4 linhas (1 tamanho x 2 processos x 2 repetições)" [ "$(tail -n +2 "$CSV" | wc -l)" -eq 4 ]
        vazios=$(tail -n +2 "$CSV" | awk -F, '{for(i=1;i<=NF;i++) if($i=="") c++} END{print c+0}')
        DETALHE="$vazios campos vazios"
        verifica "nenhum campo vazio no CSV" [ "$vazios" -eq 0 ]
        verifica "coluna versao = v3_py" bash -c "tail -n +2 '$CSV' | awk -F, '\$2 != \"v3_py\" { bad=1 } END { exit bad }'"
    else
        falha "CSV do benchmark não foi criado"
    fi
else
    pula "benchmark_radix_par_v5.sh não encontrado"
fi

# =============================================================
if [ "$GRANDE" = "1" ]; then
    grupo "T8 — Entrada real de 10M"
    f="$ARQ_GRANDES/radix_geral_10M.txt"
    if [ -f "$f" ]; then
        n=$(wc -l < "$f")
        "$SORT_BIN" -n "${SORT_OPTS[@]}" "$f" > "$T/ref_g.txt"
        for th in 1 4 8; do
            executa "${PY[@]}" "$f" "$T/out_g.txt" "$n" "$th"
            DETALHE="rc=$RC"
            verifica "10M com $th processos: idêntico ao sort -n" \
                bash -c "[ $RC -eq 0 ] && cmp -s '$T/ref_g.txt' '$T/out_g.txt'"
        done
        rm -f "$T/ref_g.txt" "$T/out_g.txt"
    else
        pula "$f não encontrado"
    fi
fi

# =============================================================
grupo "T9 — Desempenho (INFORMATIVO, não reprova)"
gerar unif9 200000 21 "$T/in.txt"
S1=""
for th in 1 2 4; do
    "${PY[@]}" "$T/in.txt" "$T/out.txt" 200000 "$th" 2> "$T/err"
    s=$(valor TEMPO_SORT_S "$T/err"); [ "$th" = 1 ] && S1=$s
    log "  [INFO]  200k, $th processo(s): sort=${s}s  ($(awk -v s="$s" 'BEGIN{printf "%.0f", s/200000/9*1e9}') ns por elemento por passada)"
done
log "  [INFO]  extrapolação linear para 10M com 1 processo: ~$(awk -v s="$S1" 'BEGIN{printf "%.0f", s*50}') s nesta máquina"

# =============================================================
log ""
log "================================================"
log "RESULTADO: $PASS OK, $FAIL FALHA(S), $SKIP PULADO(S)"
log "Relatório: $RELATORIO"
log "================================================"
[ $FAIL -eq 0 ]
