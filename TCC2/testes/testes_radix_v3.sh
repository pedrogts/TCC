#!/usr/bin/env bash
# =============================================================
# Bateria de testes — radix_paralelo_v3.c + benchmark_radix_par_v5.sh
#
# Coloque na mesma pasta:
#   radix_paralelo_v3.c  benchmark_radix_par_v5.sh  testes_radix_v3.sh
#   (opcional) radix_paralelo_v2.c  -> habilita a comparação v2 x v3
#
# Uso:
#   ./testes_radix_v3.sh                 # bateria completa (rápida, ~2-5 min)
#   GRANDE=1 ./testes_radix_v3.sh        # + testes com 10M/100M e desempenho
#   ARQ_GRANDES=~/Downloads/arquivos_teste GRANDE=1 ./testes_radix_v3.sh
#
# Grupos:
#   T0  compilação (avisos = erro) e builds de teste
#   T1  corretude x GNU sort (distribuições x tamanhos x threads)
#   T2  número de threads (inclui cada região paralela, via -DRADIX_DEBUG)
#   T3  validação de argumentos
#   T4  validação do arquivo de entrada
#   T5  escrita da saída (erros, disco cheio, atomicidade)
#   T6  métricas de tempo (presença e coerência)
#   T7  AddressSanitizer + UndefinedBehaviorSanitizer
#   T8  ThreadSanitizer + Archer (condições de corrida) — requer clang
#   T9  regressão: v2 x v3 (se radix_paralelo_v2.c estiver presente)
#   T10 benchmark v5: execução real + detecção de programas defeituosos
#   T11 (GRANDE=1) entradas reais de 10M/100M
#   T12 (GRANDE=1) desempenho — informativo, não reprova
#
# Saída: resumo na tela e relatorio_testes_<data>.txt. Código de
# saída 0 somente se TODOS os testes passarem.
# =============================================================
set -uo pipefail
export LC_ALL=C
unset OMP_NUM_THREADS OMP_THREAD_LIMIT OMP_DYNAMIC OMP_PROC_BIND OMP_PLACES

AQUI="$(cd "$(dirname "$0")" && pwd)"
FONTE="${FONTE:-$AQUI/radix_paralelo_v3.c}"
FONTE_V2="${FONTE_V2:-$AQUI/radix_paralelo_v2.c}"
BENCH="${BENCH:-$AQUI/benchmark_radix_par_v5.sh}"
GRANDE="${GRANDE:-0}"
ARQ_GRANDES="${ARQ_GRANDES:-$HOME/Downloads/arquivos_teste}"
RELATORIO="$AQUI/relatorio_testes_$(date +%Y%m%d_%H%M%S).txt"

[ -f "$FONTE" ] || { echo "Erro: $FONTE não encontrado"; exit 1; }
[ -f "$BENCH" ] || { echo "Erro: $BENCH não encontrado"; exit 1; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0; SKIP=0
NPROC="$(nproc)"

log()   { echo "$*" | tee -a "$RELATORIO"; }
ok()    { PASS=$((PASS + 1)); log "  [OK]    $1"; }
falha() { FAIL=$((FAIL + 1)); log "  [FALHA] $1"; [ -n "${2:-}" ] && log "          $2"; }
pula()  { SKIP=$((SKIP + 1)); log "  [PULA]  $1"; }
grupo() { log ""; log "== $1 =="; }

# verifica "descrição" comando...   (passa se o comando retornar 0)
verifica() { local d=$1; shift; if "$@"; then ok "$d"; else falha "$d" "${DETALHE:-}"; fi; DETALHE=""; }
DETALHE=""

valor() { sed -n "s/^$1=//p" "$2" | head -1; }

# executa: RC = código de saída; stderr em $T/err
executa() { "$@" 2> "$T/err"; RC=$?; }

# gera entradas: gerar <dist> <n> <seed> <arquivo>
gerar() {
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

# confere saída contra GNU sort (primeiros n números da entrada)
confere() {   # <entrada> <saida> <n>
    head -n "$3" "$1" | "$SORT_BIN" -n | cmp -s - "$2"
}

# Oráculo: GNU sort. No Ubuntu 26.04 o 'sort' padrão é o uutils (Rust),
# que corrompeu a referência com -S; o GNU vem como 'gnusort'.
if [ -z "${SORT_BIN:-}" ]; then
    SORT_BIN=sort
    for c in gnusort gsort sort; do
        command -v "$c" >/dev/null && "$c" --version 2>/dev/null | head -1 | grep -q GNU && { SORT_BIN=$c; break; }
    done
fi
export SORT_BIN
# buffer explícito só no GNU sort (100M sem -S pode estourar a RAM; o -S do uutils é defeituoso)
SORT_OPTS=()
"$SORT_BIN" --version 2>/dev/null | head -1 | grep -q GNU && SORT_OPTS=(-S 25%)

# confere uma referência sem depender do sort: linhas, ordem e soma mod 1e9+7
ref_valida() {   # <entrada> <ref> <n>  -> imprime o problema (vazio = ok)
    local l o a b
    l=$(wc -l < "$2"); [ "$l" -eq "$3" ] || { echo "$l linhas, esperado $3"; return; }
    o=$(awk 'NR > 1 && $1 + 0 < p { print "NAO"; exit } { p = $1 + 0 }' "$2")
    [ -z "$o" ] || { echo "fora de ordem"; return; }
    a=$(head -n "$3" "$1" | awk '{ s = (s + $1) % 1000000007 } END { printf "%d", s }')
    b=$(awk '{ s = (s + $1) % 1000000007 } END { printf "%d", s }' "$2")
    [ "$a" = "$b" ] || echo "elementos diferentes da entrada"
}

log "Bateria de testes v3 — $(date -Iseconds)"
log "Máquina: $(uname -srm), $NPROC CPUs lógicas, $(gcc --version | head -1)"
log "Fonte: $FONTE"
log "Oráculo (sort): $SORT_BIN — $("$SORT_BIN" --version 2>/dev/null | head -1)"
"$SORT_BIN" --version 2>/dev/null | head -1 | grep -q GNU || \
    log "AVISO: o oráculo não é o GNU sort; as referências grandes (T11) serão validadas"

# =============================================================
grupo "T0 — Compilação"
CFLAGS_AVISOS="-std=c11 -Wall -Wextra -Wpedantic -Wshadow -Wconversion -Werror"
verifica "gcc -O2 com $CFLAGS_AVISOS (nenhum aviso)" \
    gcc -O2 -fopenmp $CFLAGS_AVISOS "$FONTE" -o "$T/radix"
BIN="$T/radix"
[ -x "$BIN" ] || { log "Compilação falhou — abortando."; exit 1; }
verifica "build de depuração (-DRADIX_DEBUG)" gcc -O2 -fopenmp -DRADIX_DEBUG "$FONTE" -o "$T/radix_dbg"
verifica "build -O3 -march=native (otimização agressiva)" gcc -O3 -march=native -fopenmp "$FONTE" -o "$T/radix_o3"
verifica "build ASan+UBSan" gcc -O1 -g -fopenmp -fsanitize=address,undefined -fno-sanitize-recover=all \
    -fno-omit-frame-pointer "$FONTE" -o "$T/radix_asan"

# =============================================================
grupo "T1 — Corretude contra GNU sort"
DISTS="unif9 intmax iguais zeros cresc decresc poucos limites"
TAMS="1 2 3 7 10 100 1000 12345 200000"
THS="1 2 3 4 7 8 16 32"
total=0; erros=0; primeiro_erro=""
for d in $DISTS; do
    for n in $TAMS; do
        gerar "$d" "$n" "$n" "$T/in.txt"
        head -n "$n" "$T/in.txt" | "$SORT_BIN" -n > "$T/ref.txt"
        for th in $THS; do
            total=$((total + 1))
            "$BIN" "$T/in.txt" "$T/out.txt" "$n" "$th" 2> "$T/err"; rc=$?
            if [ $rc -ne 0 ] || ! cmp -s "$T/ref.txt" "$T/out.txt"; then
                erros=$((erros + 1)); [ -z "$primeiro_erro" ] && primeiro_erro="dist=$d n=$n th=$th rc=$rc"
            fi
        done
    done
done
DETALHE="primeiro erro: $primeiro_erro"
verifica "$total combinações (8 distribuições x 9 tamanhos x 8 threads) idênticas ao sort -n" [ "$erros" -eq 0 ]

total=0; erros=0
for d in unif9 intmax; do
    gerar "$d" 1000000 7 "$T/in.txt"; "$SORT_BIN" -n "$T/in.txt" > "$T/ref.txt"
    for th in 1 2 4 8 "$NPROC"; do
        for b in "$BIN" "$T/radix_o3"; do
            total=$((total + 1))
            "$b" "$T/in.txt" "$T/out.txt" 1000000 "$th" 2>/dev/null && cmp -s "$T/ref.txt" "$T/out.txt" || erros=$((erros + 1))
        done
    done
done
verifica "1M elementos (9 e 10 dígitos), builds -O2 e -O3, $total execuções corretas" [ "$erros" -eq 0 ]

gerar unif9 100000 3 "$T/in.txt"
"$BIN" "$T/in.txt" "$T/o1.txt" 100000 1 2>/dev/null
iguais=1
for th in 2 3 5 8 13 32; do
    "$BIN" "$T/in.txt" "$T/o2.txt" 100000 "$th" 2>/dev/null; cmp -s "$T/o1.txt" "$T/o2.txt" || iguais=0
done
verifica "determinismo: saída idêntica para 1, 2, 3, 5, 8, 13 e 32 threads" [ $iguais -eq 1 ]

# =============================================================
grupo "T2 — Número de threads"
gerar unif9 50000 11 "$T/in.txt"
errs=0
for th in 1 2 3 4 8 16 32; do
    "$BIN" "$T/in.txt" "$T/out.txt" 50000 "$th" 2> "$T/err"
    [ "$(valor N_THREADS "$T/err")" = "$th" ] || errs=$((errs + 1))
done
verifica "N_THREADS informado = pedido (1,2,3,4,8,16,32)" [ $errs -eq 0 ]

errs=0
for th in 1 3 8 32; do
    "$T/radix_dbg" "$T/in.txt" "$T/out.txt" 50000 "$th" 2> "$T/err"
    nreg=$(grep -c '^DEBUG_REGIAO' "$T/err")
    nerr=$(grep '^DEBUG_REGIAO' "$T/err" | grep -vc "threads=$th$")
    # aquecimento + get_max + 9 passadas = 11 regiões
    { [ "$nreg" -eq 11 ] && [ "$nerr" -eq 0 ]; } || { errs=$((errs + 1)); DETALHE="th=$th: $nreg regiões, $nerr com tamanho errado"; }
done
verifica "TODAS as regiões paralelas (aquecimento, get_max, 9 passadas) usam o nº pedido" [ $errs -eq 0 ]

OMP_NUM_THREADS=3 "$BIN" "$T/in.txt" "$T/out.txt" 50000 2> "$T/err"
verifica "sem 4º argumento, respeita OMP_NUM_THREADS=3" [ "$(valor N_THREADS "$T/err")" = "3" ]

rm -f "$T/out.txt"
OMP_THREAD_LIMIT=2 "$BIN" "$T/in.txt" "$T/out.txt" 50000 4 2> "$T/err"; RC=$?
DETALHE="rc=$RC"
verifica "OMP_THREAD_LIMIT=2 pedindo 4: aborta com código 3 e não gera saída" \
    bash -c "[ $RC -eq 3 ] && [ ! -e '$T/out.txt' ] && grep -q 'entregou 2' '$T/err'"

OMP_DYNAMIC=true "$BIN" "$T/in.txt" "$T/out.txt" 50000 8 2> "$T/err"; RC=$?
verifica "OMP_DYNAMIC=true pedindo 8: usa 8 e ordena corretamente" \
    bash -c "[ $RC -eq 0 ] && [ \"\$(sed -n 's/^N_THREADS=//p' '$T/err')\" = 8 ]"
confere "$T/in.txt" "$T/out.txt" 50000 || falha "OMP_DYNAMIC=true: saída incorreta"

gerar unif9 3 1 "$T/in3.txt"
"$BIN" "$T/in3.txt" "$T/out.txt" 3 16 2>/dev/null; RC=$?
verifica "n (3) menor que nº de threads (16)" bash -c "[ $RC -eq 0 ]"
confere "$T/in3.txt" "$T/out.txt" 3 || falha "n < threads: saída incorreta"

# =============================================================
grupo "T3 — Argumentos"
gerar unif9 100 1 "$T/in.txt"
casos_args=(
  "sem argumentos|"
  "só 2 argumentos|$T/in.txt $T/out.txt"
  "quantidade '1e6'|$T/in.txt $T/out.txt 1e6"
  "quantidade 'abc'|$T/in.txt $T/out.txt abc"
  "quantidade '0'|$T/in.txt $T/out.txt 0"
  "quantidade '-5'|$T/in.txt $T/out.txt -5"
  "quantidade '10x'|$T/in.txt $T/out.txt 10x"
  "quantidade > INT_MAX|$T/in.txt $T/out.txt 99999999999"
  "threads '0'|$T/in.txt $T/out.txt 100 0"
  "threads 'x'|$T/in.txt $T/out.txt 100 x"
  "threads '-1'|$T/in.txt $T/out.txt 100 -1"
  "threads '2.5'|$T/in.txt $T/out.txt 100 2.5"
  "threads 5000 (> 1024)|$T/in.txt $T/out.txt 100 5000"
  "argumentos demais|$T/in.txt $T/out.txt 100 2 extra"
)
for c in "${casos_args[@]}"; do
    desc="${c%%|*}"; args="${c#*|}"
    # shellcheck disable=SC2086
    "$BIN" $args 2> "$T/err"; RC=$?
    DETALHE="rc=$RC: $(head -1 "$T/err")"
    verifica "$desc -> código 1" [ $RC -eq 1 ]
done
executa "$BIN" "$T/in.txt" "$T/out.txt" "" 2
verifica "quantidade vazia -> código 1" [ $RC -eq 1 ]

# =============================================================
grupo "T4 — Arquivo de entrada"
entrada_erro() {   # <descrição> <conteúdo printf> <quantidade> <trecho esperado na mensagem>
    printf "$2" > "$T/e.txt"; rm -f "$T/out.txt"
    executa "$BIN" "$T/e.txt" "$T/out.txt" "$3" 2
    DETALHE="rc=$RC: $(head -1 "$T/err")"
    verifica "$1 -> código 2, mensagem clara, sem saída" \
        bash -c "[ $RC -eq 2 ] && grep -qi '$4' '$T/err' && [ ! -e '$T/out.txt' ]"
}
executa "$BIN" "$T/nao_existe.txt" "$T/out.txt" 10 2
verifica "arquivo inexistente -> código 2" [ $RC -eq 2 ]
entrada_erro "arquivo vazio"                     ""                          1 "apenas 0"
entrada_erro "menos números que o pedido"         "5\n3\n1\n"                 10 "apenas 3"
entrada_erro "separado por vírgulas"              "10,3,7\n"                  3 "inválido"
entrada_erro "linha de cabeçalho"                 "# numeros\n10\n3\n"        2 "linha 1"
entrada_erro "número negativo"                    "5\n-3\n10\n"               3 "negativo"
entrada_erro "valor > INT_MAX (2147483648)"       "1\n2147483648\n"           2 "maior que"
entrada_erro "valor com 11 dígitos"               "99999999999\n"             1 "maior que"
entrada_erro "letra colada ao número (12a)"       "12a\n5\n"                  2 "logo após"
entrada_erro "número decimal (1.5)"               "1.5\n2\n"                  2 "logo após"
entrada_erro "BOM UTF-8 no início"                "\xEF\xBB\xBF5\n3\n"        2 "inválido"
entrada_erro "erro na linha 4 é reportado"        "1\n2\n3\nx\n"              4 "linha 4"

printf "30\r\n10\r\n20\r\n" > "$T/e.txt"
executa "$BIN" "$T/e.txt" "$T/out.txt" 3 2
verifica "finais de linha CRLF (Windows) aceitos" bash -c "[ $RC -eq 0 ] && [ \"\$(cat '$T/out.txt' | tr '\n' ' ')\" = '10 20 30 ' ]"
printf "30 10\t20\n\n  5" > "$T/e.txt"
executa "$BIN" "$T/e.txt" "$T/out.txt" 4 2
verifica "espaços, tabs, linhas vazias e sem \\n final aceitos" bash -c "[ $RC -eq 0 ] && [ \"\$(cat '$T/out.txt' | tr '\n' ' ')\" = '5 10 20 30 ' ]"
printf "5\n2147483647\n0\n" > "$T/e.txt"
executa "$BIN" "$T/e.txt" "$T/out.txt" 3 2
verifica "0 e INT_MAX aceitos e ordenados" bash -c "[ $RC -eq 0 ] && [ \"\$(cat '$T/out.txt' | tr '\n' ' ')\" = '0 5 2147483647 ' ]"
gerar unif9 1000 5 "$T/in.txt"
executa "$BIN" "$T/in.txt" "$T/out.txt" 600 2
verifica "arquivo com mais números: lê os 600 primeiros, avisa e ordena corretamente" \
    bash -c "[ $RC -eq 0 ] && grep -q 'Aviso' '$T/err' && [ \$(wc -l < '$T/out.txt') -eq 600 ]"
confere "$T/in.txt" "$T/out.txt" 600 || falha "prefixo de 600: saída incorreta"

# =============================================================
grupo "T5 — Escrita da saída"
gerar unif9 200000 9 "$T/in.txt"
executa "$BIN" "$T/in.txt" "$T/nao_existe_dir/out.txt" 200000 2
verifica "pasta de saída inexistente -> código 5" [ $RC -eq 5 ]

# disco cheio simulado: limite de tamanho de arquivo (ulimit -f, em blocos de 1 KiB)
echo "ANTIGO" > "$T/out.txt"
( ulimit -f 100; trap '' XFSZ; exec "$BIN" "$T/in.txt" "$T/out.txt" 200000 2 ) 2> "$T/err"; RC=$?
DETALHE="rc=$RC: $(grep -m1 Erro "$T/err")"
verifica "disco cheio (ulimit -f): código 5" [ $RC -eq 5 ]
verifica "disco cheio: arquivo anterior preservado intacto (escrita atômica)" [ "$(cat "$T/out.txt")" = "ANTIGO" ]
verifica "disco cheio: nenhum .tmp incompleto deixado para trás" [ ! -e "$T/out.txt.tmp" ]

executa "$BIN" "$T/in.txt" "$T/out.txt" 200000 2
verifica "saída substitui arquivo existente e fica completa (200000 linhas)" \
    bash -c "[ $RC -eq 0 ] && [ \$(wc -l < '$T/out.txt') -eq 200000 ] && [ ! -e '$T/out.txt.tmp' ]"
verifica "saída só com LF (sem \\r)" bash -c "! grep -q \$'\\r' '$T/out.txt'"
executa "$BIN" "$T/in.txt" /dev/null 200000 2
verifica "saída em /dev/null funciona e /dev/null continua dispositivo" bash -c "[ $RC -eq 0 ] && [ -c /dev/null ]"

# =============================================================
grupo "T6 — Métricas de tempo"
gerar unif9 500000 13 "$T/in.txt"
executa "$BIN" "$T/in.txt" "$T/out.txt" 500000 2
faltando=""
for k in VERSAO N_THREADS N_PASSADAS TEMPO_LEITURA_S TEMPO_SORT_S TEMPO_VERIFICACAO_S TEMPO_ESCRITA_S TEMPO_DECORRIDO_S VERIFICACAO; do
    [ -n "$(valor $k "$T/err")" ] || faltando="$faltando $k"
done
DETALHE="faltando:$faltando"
verifica "todas as métricas presentes no stderr" [ -z "$faltando" ]
coerente=$(awk -v l="$(valor TEMPO_LEITURA_S "$T/err")" -v s="$(valor TEMPO_SORT_S "$T/err")" \
               -v v="$(valor TEMPO_VERIFICACAO_S "$T/err")" -v e="$(valor TEMPO_ESCRITA_S "$T/err")" \
               -v d="$(valor TEMPO_DECORRIDO_S "$T/err")" \
               'BEGIN { print (l > 0 && s > 0 && v >= 0 && e > 0 && l + s + v + e <= d) ? 1 : 0 }')
verifica "tempos positivos e leitura+sort+verificação+escrita <= decorrido" [ "$coerente" = 1 ]
verifica "VERSAO=v3" [ "$(valor VERSAO "$T/err")" = "v3" ]
passadas_ok=1
for par in "unif9 9" "intmax 10" "poucos 1" "zeros 0"; do
    set -- $par
    gerar "$1" 1000 1 "$T/p.txt"
    "$BIN" "$T/p.txt" "$T/out.txt" 1000 2 2> "$T/err"
    [ "$(valor N_PASSADAS "$T/err")" = "$2" ] || { passadas_ok=0; DETALHE="$1: esperado $2, obtido $(valor N_PASSADAS "$T/err")"; }
done
verifica "N_PASSADAS = nº de dígitos do máximo (9, 10, 1, 0)" [ $passadas_ok -eq 1 ]

# =============================================================
grupo "T7 — AddressSanitizer + UBSan"
if [ -x "$T/radix_asan" ]; then
    export ASAN_OPTIONS="detect_leaks=1:abort_on_error=0" UBSAN_OPTIONS="print_stacktrace=1"
    problemas=0
    for d in unif9 intmax limites zeros; do
        for n in 1 5 1000 100000; do
            gerar "$d" "$n" 2 "$T/in.txt"
            for th in 1 2 3 8; do
                "$T/radix_asan" "$T/in.txt" "$T/out.txt" "$n" "$th" 2> "$T/err"; rc=$?
                if [ $rc -ne 0 ] || grep -qE "runtime error|AddressSanitizer|LeakSanitizer" "$T/err" \
                   || ! confere "$T/in.txt" "$T/out.txt" "$n"; then
                    problemas=$((problemas + 1)); DETALHE="$d n=$n th=$th: $(grep -m1 -E 'runtime error|Sanitizer' "$T/err")"
                fi
            done
        done
    done
    verifica "64 execuções válidas sem erro de memória, UB ou vazamento" [ $problemas -eq 0 ]
    problemas=0
    for conteudo in "" "5\n-3\n" "1\n2147483648\n" "10,3\n" "5\n3\n"; do
        printf "$conteudo" > "$T/e.txt"
        "$T/radix_asan" "$T/e.txt" "$T/out.txt" 3 2 2> "$T/err"
        grep -qE "runtime error|AddressSanitizer|LeakSanitizer" "$T/err" && problemas=$((problemas + 1))
    done
    gerar unif9 200000 9 "$T/in.txt"
    ( ulimit -f 100; trap '' XFSZ; exec "$T/radix_asan" "$T/in.txt" "$T/out.txt" 200000 2 ) 2> "$T/err"
    grep -qE "runtime error|AddressSanitizer|LeakSanitizer" "$T/err" && problemas=$((problemas + 1))
    verifica "caminhos de erro (entrada inválida, disco cheio) sem erro de memória/vazamento" [ $problemas -eq 0 ]
    unset ASAN_OPTIONS UBSAN_OPTIONS
else
    pula "build ASan indisponível"
fi

# =============================================================
grupo "T8 — ThreadSanitizer + Archer (corridas de dados)"
ARCHER="$(ls /usr/lib/llvm-*/lib/libarcher.so 2>/dev/null | tail -1)"
if command -v clang >/dev/null && [ -n "$ARCHER" ] && \
   clang -O1 -g -fopenmp -fsanitize=thread "$FONTE" -o "$T/radix_tsan" 2>/dev/null; then
    echo "called_from_lib:libomp.so.5" > "$T/supp.txt"
    export TSAN_OPTIONS="suppressions=$T/supp.txt" OMP_TOOL_LIBRARIES="$ARCHER"
    # controle positivo: um programa COM corrida precisa ser detectado
    cat > "$T/corrida.c" <<'EOF'
#include <stdio.h>
int main(void) { int s = 0;
  #pragma omp parallel for num_threads(4)
  for (int i = 0; i < 100000; i++) s += i;
  printf("%d\n", s); return 0; }
EOF
    clang -O1 -g -fopenmp -fsanitize=thread "$T/corrida.c" -o "$T/corrida" 2>/dev/null
    "$T/corrida" > /dev/null 2> "$T/err"
    verifica "controle positivo: TSan+Archer detecta corrida proposital" grep -q "WARNING: ThreadSanitizer" "$T/err"
    corridas=0
    for n in 1000 50000; do
        gerar intmax "$n" 4 "$T/in.txt"
        for th in 2 3 4 8; do
            "$T/radix_tsan" "$T/in.txt" "$T/out.txt" "$n" "$th" 2> "$T/err"
            if grep -q "WARNING: ThreadSanitizer" "$T/err"; then
                corridas=$((corridas + 1)); DETALHE="n=$n th=$th: $(grep -m1 SUMMARY "$T/err")"
            fi
            confere "$T/in.txt" "$T/out.txt" "$n" || corridas=$((corridas + 1))
        done
    done
    verifica "radix v3: nenhuma corrida de dados (8 execuções, 2 a 8 threads)" [ $corridas -eq 0 ]
    unset TSAN_OPTIONS OMP_TOOL_LIBRARIES
else
    pula "clang + libarcher não disponíveis (Ubuntu: sudo apt install clang libomp-dev libclang-rt-dev)"
fi

# =============================================================
grupo "T9 — Regressão v2 x v3"
if [ -f "$FONTE_V2" ] && gcc -O2 -fopenmp "$FONTE_V2" -o "$T/radix_v2" 2>/dev/null; then
    diferencas=0
    for d in unif9 poucos cresc decresc; do
        gerar "$d" 300000 21 "$T/in.txt"
        for th in 1 2 4; do
            "$T/radix_v2" "$T/in.txt" "$T/o2.txt" 300000 "$th" 2>/dev/null
            "$BIN"        "$T/in.txt" "$T/o3.txt" 300000 "$th" 2>/dev/null
            cmp -s "$T/o2.txt" "$T/o3.txt" || diferencas=$((diferencas + 1))
        done
    done
    verifica "entradas válidas (9 dígitos): v3 produz exatamente a mesma saída da v2" [ $diferencas -eq 0 ]
    # demonstração dos defeitos da v2 que a v3 corrige
    gerar unif9 200000 1 "$T/in.txt"
    OMP_THREAD_LIMIT=2 "$T/radix_v2" "$T/in.txt" "$T/o2.txt" 200000 4 2>/dev/null
    confere "$T/in.txt" "$T/o2.txt" 200000 && r2="ordenou" || r2="saída ERRADA sem erro"
    log "  [INFO]  v2 com OMP_THREAD_LIMIT=2 pedindo 4: $r2 (v3: aborta com código 3)"
    printf "10,3,7\n" > "$T/e.txt"; "$T/radix_v2" "$T/e.txt" "$T/o2.txt" 3 2>/dev/null; rc2=$?
    log "  [INFO]  v2 com entrada '10,3,7': código $rc2, $(wc -l < "$T/o2.txt") linha(s) de saída (v3: código 2)"
else
    pula "radix_paralelo_v2.c não encontrado (opcional)"
fi

# =============================================================
grupo "T10 — Benchmark v5"
if command -v shellcheck >/dev/null; then
    verifica "shellcheck sem avisos" shellcheck -S warning "$BENCH"
else
    pula "shellcheck não instalado"
fi

B="$T/bench"; mkdir -p "$B/arquivos_teste"
cp "$BIN" "$B/radix_paralelo_v3"
gerar unif9 100000 42 "$B/arquivos_teste/radix_geral_100k.txt"
gerar unif9 300000 43 "$B/arquivos_teste/radix_geral_300k.txt"

BASE_DIR="$B" TAMANHOS="100000 300000" THREADS="1 2 3" REPETICOES=3 AQUECIMENTO=1 ENERGIA=0 \
    bash "$BENCH" > "$T/bench.out" 2>&1; RC=$?
CSV=$(ls "$B"/metricas_radix_par_v5_*.csv 2>/dev/null | head -1)
DETALHE="rc=$RC; $(tail -3 "$T/bench.out" | tr '\n' ' ')"
verifica "benchmark real termina com sucesso" [ $RC -eq 0 ]
if [ -n "$CSV" ]; then
    verifica "CSV com 18 linhas (2 tamanhos x 3 threads x 3 repetições)" [ "$(tail -n +2 "$CSV" | wc -l)" -eq 18 ]
    vazios=$(tail -n +2 "$CSV" | awk -F, '{ for (i = 1; i <= NF; i++) if ($i == "") c++ } END { print c + 0 }')
    DETALHE="$vazios campos vazios"
    verifica "nenhum campo vazio no CSV" [ "$vazios" -eq 0 ]
    verifica "threads reais = pedidas em todas as linhas" \
        bash -c "tail -n +2 '$CSV' | awk -F, '\$7 != \$8 { bad = 1 } END { exit bad }'"
    verifica "coluna versao = v3" bash -c "tail -n +2 '$CSV' | awk -F, '\$2 != \"v3\" { bad = 1 } END { exit bad }'"
    verifica "resumo com mediana e speedup impresso" grep -q "speedup" "$T/bench.out"
    verifica "pasta temporária removida ao final" bash -c "! ls -d '$B'/.bench_v5_* >/dev/null 2>&1"
else
    falha "CSV de tempo não foi criado"
fi

# programas defeituosos: o benchmark PRECISA abortar
mk_falso() {   # <nome> <corpo que roda após executar o programa real>
    cat > "$B/$1" <<EOF
#!/usr/bin/env bash
"$B/radix_paralelo_v3" "\$@" 2> "$B/.err_real"; rc=\$?
$2
EOF
    chmod +x "$B/$1"
}
mk_falso trunca    'cat "'"$B"'/.err_real" >&2; head -n 1000 "$2" > "$2.x" && mv "$2.x" "$2"; exit $rc'
mk_falso desordena 'cat "'"$B"'/.err_real" >&2; { sed -n 2p "$2"; sed -n 1p "$2"; sed -n "3,\$p" "$2"; } > "$2.x" && mv "$2.x" "$2"; exit $rc'
mk_falso codigo3   'cat "'"$B"'/.err_real" >&2; exit 3'
mk_falso threads   'sed "s/^N_THREADS=.*/N_THREADS=64/" "'"$B"'/.err_real" >&2; exit $rc'
mk_falso semverif  'grep -v "^VERIFICACAO" "'"$B"'/.err_real" >&2; exit $rc'
mk_falso troca     'cat "'"$B"'/.err_real" >&2; sed "1s/.*/0/" "$2" > "$2.x" && mv "$2.x" "$2"; exit $rc'
# só falha a partir da 3ª execução (prova que toda repetição é validada)
mk_falso tardio    'cat "'"$B"'/.err_real" >&2; c=$(cat "'"$B"'/.cont" 2>/dev/null || echo 0); c=$((c+1)); echo $c > "'"$B"'/.cont"; [ $c -ge 3 ] && head -n 10 "$2" > "$2.x" && mv "$2.x" "$2"; exit $rc'

for f in trunca desordena codigo3 threads semverif troca tardio; do
    rm -f "$B/.cont"
    BASE_DIR="$B" PROGRAMA="./$f" TAMANHOS="100000" THREADS="2" REPETICOES=3 AQUECIMENTO=1 ENERGIA=0 \
        bash "$BENCH" > "$T/bench_f.out" 2>&1; RC=$?
    case $f in
        trunca)    d="saída truncada" ;;
        desordena) d="saída com 2 elementos trocados de posição" ;;
        codigo3)   d="programa com código de saída 3" ;;
        threads)   d="N_THREADS diferente do pedido" ;;
        semverif)  d="sem VERIFICACAO=OK" ;;
        troca)     d="um elemento substituído (ainda ordenado, mesmo nº de linhas)" ;;
        tardio)    d="falha só na 3ª execução (validação de todas as repetições)" ;;
    esac
    DETALHE="rc=$RC; $(grep -m1 ERRO "$T/bench_f.out")"
    verifica "benchmark detecta e aborta: $d" bash -c "[ $RC -ne 0 ] && grep -q ERRO '$T/bench_f.out'"
done

# sort defeituoso (imita o bug do uutils: parte uma linha em duas) -> benchmark deve abortar
mkdir -p "$T/sortruim"
{
    echo '#!/usr/bin/env bash'
    echo "\"$SORT_BIN\" \"\$@\" | awk 'NR == 2 { print substr(\$0, 1, 4); print substr(\$0, 5); next } { print }'"
} > "$T/sortruim/sort_ruim"
chmod +x "$T/sortruim/sort_ruim"
rm -rf "$B/referencias"
BASE_DIR="$B" SORT_BIN="$T/sortruim/sort_ruim" TAMANHOS="100000" THREADS="1" REPETICOES=1 AQUECIMENTO=0 ENERGIA=0 \
    bash "$BENCH" > "$T/bench_s.out" 2>&1; RC=$?
DETALHE="rc=$RC; $(grep -m1 ERRO "$T/bench_s.out")"
verifica "benchmark detecta referência corrompida pelo sort (linha partida) e aborta" \
    bash -c "[ $RC -ne 0 ] && grep -q 'INVÁLIDA' '$T/bench_s.out' && [ ! -e '$B/referencias/ref_100k.txt' ]"
rm -rf "$B/referencias"

# energia com perf/sudo simulados (valida parsing e fluxo sem RAPL real)
mkdir -p "$T/fakebin"
cat > "$T/fakebin/sudo" <<'EOF'
#!/usr/bin/env bash
while [ "${1:-}" = "-n" ] || [ "${1:-}" = "-v" ]; do [ "$1" = "-v" ] && [ $# -eq 1 ] && exit 0; shift; done
[ $# -eq 0 ] && exit 0
exec "$@"
EOF
cat > "$T/fakebin/perf" <<'EOF'
#!/usr/bin/env bash
# perf falso: "perf stat [-x S] -e EV [-o ARQ] [--] cmd..."
shift; out=""; sep=""
while [ $# -gt 0 ]; do case "$1" in
  -x) sep=$2; shift 2 ;; -e) shift 2 ;; -o) out=$2; shift 2 ;; --) shift; break ;; *) break ;; esac; done
"$@"; rc=$?
if [ -n "$out" ]; then
  { echo "# started on fake"; echo ""
    echo "123.45${sep}Joules${sep}power/energy-pkg/${sep}1000${sep}100.00${sep}${sep}"
    echo "67.89${sep}Joules${sep}power_core/energy-core/${sep}1000${sep}100.00${sep}${sep}"; } > "$out"
fi
exit $rc
EOF
chmod +x "$T/fakebin/sudo" "$T/fakebin/perf"
rm -f "$B"/energia_radix_par_v5_*.csv
PATH="$T/fakebin:$PATH" BASE_DIR="$B" TAMANHOS="100000" THREADS="1 2" REPETICOES=2 AQUECIMENTO=0 \
    bash "$BENCH" > "$T/bench_e.out" 2>&1; RC=$?
CSVE=$(ls "$B"/energia_radix_par_v5_*.csv 2>/dev/null | head -1)
DETALHE="rc=$RC; $(grep -m1 -E 'ERRO|AVISO' "$T/bench_e.out")"
verifica "energia (perf simulado): 4 linhas com pkg=123.45 e core=67.89" \
    bash -c "[ $RC -eq 0 ] && [ -n '$CSVE' ] && [ \$(tail -n +2 '$CSVE' | awk -F, '\$7 == \"123.45\" && \$8 == \"67.89\"' | wc -l) -eq 4 ]"

# =============================================================
if [ "$GRANDE" = "1" ]; then
    grupo "T11 — Entradas reais grandes ($ARQ_GRANDES)"
    for rot in 10M 100M; do
        f="$ARQ_GRANDES/radix_geral_${rot}.txt"
        [ -f "$f" ] || { pula "$f não encontrado"; continue; }
        n=$(wc -l < "$f")
        "$SORT_BIN" -n "${SORT_OPTS[@]}" "$f" > "$T/ref_grande.txt"
        DETALHE="$(ref_valida "$f" "$T/ref_grande.txt" "$n")"
        verifica "$rot: referência do '$SORT_BIN' válida (linhas, ordem, soma)" [ -z "$DETALHE" ]
        for th in 1 2 4 8 16 32; do
            executa "$BIN" "$f" "$T/out_grande.txt" "$n" "$th"
            DETALHE="rc=$RC: $(grep -m1 Erro "$T/err")"
            verifica "$rot com $th threads: idêntico ao sort -n" \
                bash -c "[ $RC -eq 0 ] && cmp -s '$T/ref_grande.txt' '$T/out_grande.txt'"
        done
        rm -f "$T/ref_grande.txt" "$T/out_grande.txt"
    done

    grupo "T12 — Desempenho (INFORMATIVO, não reprova)"
    f="$ARQ_GRANDES/radix_geral_10M.txt"
    if [ -f "$f" ]; then
        export OMP_PROC_BIND=close OMP_PLACES=cores
        for th in 1 2 4 8 16 32; do
            ts=""
            for r in 1 2 3 4 5 6; do
                "$BIN" "$f" /dev/null 10000000 "$th" 2> "$T/err"
                [ $r -gt 1 ] && ts="$ts $(valor TEMPO_SORT_S "$T/err")"   # 1ª = aquecimento
            done
            med=$(tr ' ' '\n' <<< "$ts" | grep -v '^$' | sort -g | awk '{ v[NR] = $1 } END { print (NR % 2) ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2 }')
            [ "$th" = 1 ] && base=$med
            log "  [INFO]  10M, $th threads: mediana TEMPO_SORT_S = $med s  (speedup vs 1 thread: $(awk -v b="$base" -v m="$med" 'BEGIN { printf "%.2f", b / m }')x)"
        done
        unset OMP_PROC_BIND OMP_PLACES
    else
        pula "$f não encontrado"
    fi
fi

# =============================================================
log ""
log "================================================"
log "RESULTADO: $PASS OK, $FAIL FALHA(S), $SKIP PULADO(S)"
log "Relatório: $RELATORIO"
log "================================================"
[ $FAIL -eq 0 ]
