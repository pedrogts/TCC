# Radix Sort sequencial e paralelo em C, Java e Python

Código-fonte, gerador de dados, scripts de medição, baterias de testes e resultados do Trabalho de Conclusão de Curso:

> **Comparação de desempenho do algoritmo Radix Sort entre suas versões sequencial e paralela**
> Hélio Masaru Sueta, Pedro Gabriel Takenobu Serafim e Rubens Rodrigues Luiz Sexto de Luiggi Maranesi.
> Orientação: Prof.ª Dr.ª Edith Ranzini. Ciência da Computação, PUC-SP, 2026.

O trabalho compara o Radix Sort LSD em base 10, nas versões sequencial e paralela, em C (OpenMP), Java (threads; JIT frio e aquecido) e Python (multiprocessing). São medidos o tempo da fase de ordenação, o tempo total do processo e a energia do processador (RAPL), com 10, 50 e 100 milhões de inteiros e de 1 a 32 threads.

A primeira etapa do trabalho (TCC1: Smoothsort × Radix Sort, em outra máquina) está em [`tcc1/`](tcc1/).

## Estrutura

```
gerador/      GeradorArquivosRadixV2.java   dados de entrada (semente fixa 42)
c/            paralelo/radix_paralelo_v3.c        (OpenMP)
              sequencial/radix_sequencial_v4.c
java/         paralelo/   MainRadixSortParalelo.java, RadixSortParalelo.java
              sequencial/ MainRadixSortSequencial.java, RadixSortSequencial.java
python/       paralelo/radix_paralelo_v3.py       (multiprocessing)
              sequencial/radix_sequencial_v41.py  (vetor contíguo; versão usada nas comparações)
              sequencial/radix_sequencial_v4.py   (listas nativas; só na Tabela 7)
scripts/      benchmark_radix_par_v5.sh   medição de C e Python
              benchmark_java_v3.sh        medição de Java
testes/       testes_radix_v3.sh          bateria do C paralelo
              testes_radix_py.sh          bateria do Python paralelo
              testes_radix_seq.sh         bateria das três versões sequenciais
resultados/   rodadas da monografia (ver resultados/README.md)
experimentos/ material fora da monografia (Cython)
tcc1/         primeira etapa do trabalho
```

Qual rodada gerou cada tabela da monografia está em [`resultados/README.md`](resultados/README.md).

## Ambiente usado nas medições

| Componente | Versão |
|---|---|
| Processador | AMD Ryzen 9 9950X3D (16 núcleos / 32 threads, L3 de 128 MB) |
| Sistema | Ubuntu 26.04 LTS, kernel Linux 7.0 |
| C | GCC 15.2.0 (`-O2`, `-fopenmp` na versão paralela) |
| Java | OpenJDK 25.0.4 (`-Xms4g -Xmx4g`) |
| Python | CPython 3.14.4 |
| Medição | `perf` (RAPL), `/usr/bin/time`, GNU coreutils `sort` 9.7 (referência) |

## Pré-requisitos

```bash
sudo apt install gcc openjdk-25-jdk python3 time linux-tools-common linux-tools-$(uname -r)
```

- A referência de validação precisa do **GNU sort**. No Ubuntu 26.04 o `sort` padrão é o do uutils (Rust), que corrompeu uma referência durante o trabalho; os scripts escolhem sozinhos o `gnusort`, que já vem instalado.
- A coleta de energia usa `sudo perf stat`. Sem `sudo` ou sem RAPL, os scripts avisam e pulam a energia; use `ENERGIA=0` para nem tentar.
- Para medir como na monografia, fixe o regulador de frequência: `sudo cpupower frequency-set -g performance`.

Todos os comandos abaixo são executados **na raiz do repositório**. Arquivos gerados (dados, referências, binários, CSVs novos) ficam em `trabalho/`, que está no `.gitignore`.

## 1. Gerar os dados

```bash
mkdir -p trabalho
javac -d trabalho/classes_gerador gerador/GeradorArquivosRadixV2.java
(cd trabalho && java -cp classes_gerador GeradorArquivosRadixV2)
```

Gera `trabalho/arquivos_teste/radix_geral_10M.txt`, `_50M.txt` e `_100M.txt` (cerca de 0,1, 0,5 e 1 GB), com inteiros uniformes entre 1 e 999.999.999. A semente é fixa, então os arquivos são sempre os mesmos. Para um teste rápido, passe o tamanho: `java -cp classes_gerador GeradorArquivosRadixV2 1000000` gera `radix_geral_1M.txt`.

## 2. Compilar

```bash
gcc -O2 -fopenmp c/paralelo/radix_paralelo_v3.c -o trabalho/radix_paralelo_v3
gcc -O0 c/sequencial/radix_sequencial_v4.c -o trabalho/radix_seq_O0
gcc -O2 c/sequencial/radix_sequencial_v4.c -o trabalho/radix_seq_O2
gcc -O3 c/sequencial/radix_sequencial_v4.c -o trabalho/radix_seq_O3
cp python/paralelo/radix_paralelo_v3.py python/sequencial/*.py scripts/benchmark_java_v3.sh trabalho/
```

O Java é compilado pelo próprio `benchmark_java_v3.sh`. Com o GCC 15.2.0 do Ubuntu 26.04, os executáveis gerados têm exatamente o sha256 registrado nos arquivos `ambiente_*.txt` dos resultados.

Cada programa recebe `<entrada> <saída> <quantidade> [threads]`, por exemplo:

```bash
trabalho/radix_paralelo_v3 trabalho/arquivos_teste/radix_geral_1M.txt /tmp/saida.txt 1000000 8
```

## 3. Rodar as baterias de testes

```bash
FONTE="$PWD/c/paralelo/radix_paralelo_v3.c" BENCH="$PWD/scripts/benchmark_radix_par_v5.sh" \
  bash testes/testes_radix_v3.sh

PROGRAMA_PY="$PWD/python/paralelo/radix_paralelo_v3.py" BENCH="$PWD/scripts/benchmark_radix_par_v5.sh" \
  bash testes/testes_radix_py.sh

FONTE_C="$PWD/c/sequencial/radix_sequencial_v4.c" JAVA_DIR="$PWD/java/sequencial" \
PROG_PY="$PWD/python/sequencial/radix_sequencial_v41.py" \
BENCH_V5="$PWD/scripts/benchmark_radix_par_v5.sh" BENCH_JAVA="$PWD/scripts/benchmark_java_v3.sh" \
  bash testes/testes_radix_seq.sh
```

Cada bateria compara a saída com o GNU sort em várias distribuições, tamanhos e números de threads, e testa argumentos inválidos, entradas malformadas e falhas de escrita. O relatório fica em `testes/relatorio_testes_*.txt`.

Resultado esperado: o C paralelo e as três versões sequenciais passam em tudo. O Python paralelo ordena corretamente em todos os casos, mas tem **10 falhas conhecidas de robustez** no tratamento de entradas inválidas (por exemplo, traceback em vez de mensagem de erro); elas estão descritas na seção 4.5 da monografia e não afetam as medições, que só usam entradas válidas.

## 4. Medir

Sem variáveis, os scripts usam a configuração da monografia: 10, 50 e 100 milhões, 1 a 32 threads, 10 repetições, 1 aquecimento, ordem embaralhada e energia. Cada rodada grava `metricas_*.csv`, `energia_*.csv` e `ambiente_*.txt` em `trabalho/`.

```bash
cd trabalho

# C e Python paralelos (Tabelas 8 a 10)
BASE_DIR="$PWD" bash ../scripts/benchmark_radix_par_v5.sh
BASE_DIR="$PWD" PROGRAMA=./radix_paralelo_v3.py bash ../scripts/benchmark_radix_par_v5.sh

# C e Python sequenciais (Tabelas 4, 5 e 7)
for o in O0 O2 O3; do BASE_DIR="$PWD" PROGRAMA=./radix_seq_$o THREADS=1 bash ../scripts/benchmark_radix_par_v5.sh; sleep 1; done
BASE_DIR="$PWD" PROGRAMA=./radix_sequencial_v41.py THREADS=1 bash ../scripts/benchmark_radix_par_v5.sh
BASE_DIR="$PWD" PROGRAMA=./radix_sequencial_v4.py  THREADS=1 bash ../scripts/benchmark_radix_par_v5.sh

# Java paralelo, JIT frio e aquecido (Tabela 9)
SRC_DIR=../java/paralelo GEN_DIR=. bash benchmark_java_v3.sh
SRC_DIR=../java/paralelo GEN_DIR=. AQUECER_JIT=1 bash benchmark_java_v3.sh

# Java sequencial: sem JIT, JIT frio e JIT aquecido (Tabela 6)
SRC_DIR=../java/sequencial GEN_DIR=. THREADS=1 JAVA_OPTS="-Xms4g -Xmx4g -Xint" bash benchmark_java_v3.sh
SRC_DIR=../java/sequencial GEN_DIR=. THREADS=1 bash benchmark_java_v3.sh
SRC_DIR=../java/sequencial GEN_DIR=. THREADS=1 AQUECER_JIT=1 bash benchmark_java_v3.sh
```

Para um teste rápido, gere os dados de 1 milhão e rode antes `export TAMANHOS=1000000 REPETICOES=1 ENERGIA=0`. Os nomes dos arquivos de saída têm data e hora com resolução de segundos: duas rodadas que comecem no mesmo segundo gravam no mesmo arquivo, e a segunda apaga a primeira. Nas rodadas completas isso não acontece; nos testes rápidos, espere 1 segundo entre um comando e outro (como no laço acima).

Outras variáveis (`THREADS`, `AQUECIMENTO`, `EMBARALHAR`, `OMP_PROC_BIND`, `PIN`, `SORT_BIN`) estão descritas no cabeçalho de cada script.

Tempo aproximado de cada rodada completa (medição de tempo; a rodada de energia acrescenta cerca de 40%): C paralelo, 7 minutos; cada Java paralelo, 10 minutos; Java sem JIT, 25 minutos; Python paralelo, 3 horas; Python sequencial, 1 hora (vetor) e 1 h 40 (listas).

## Validação

Cada execução, inclusive as de aquecimento, só é aceita se o programa terminar com código 0, informar `VERIFICACAO=OK` (vetor ordenado, soma e XOR iguais aos da entrada), usar o número de threads pedido e gravar uma saída idêntica, byte a byte, à referência gerada pelo GNU sort. A própria referência é validada antes do uso (número de linhas, ordem e soma). Qualquer falha interrompe a rodada e guarda o log em `falhas_*/`.
