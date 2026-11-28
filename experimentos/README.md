# Experimentos fora da monografia

Material produzido durante o TCC2 que **não** foi usado em nenhuma tabela ou figura da monografia. Fica aqui para registro; não faz parte do experimento descrito nos capítulos 4 e 5.

## `cython/`

Versão sequencial do Radix Sort em Python com o núcleo da ordenação compilado com Cython (`VERSAO=v4.1-cython-seq`). A monografia só cita Cython como trabalho futuro (capítulo 6).

Compilar e rodar (precisa do pacote Cython: `pip install cython`):

```bash
cd experimentos/cython
python3 setup.py build_ext --inplace
python3 main_cython.py ../../trabalho/arquivos_teste/radix_geral_1M.txt /tmp/saida.txt 1000000 1
```

**Defeito conhecido (não corrigido, para não alterar o código registrado):** em `radix_core.pyx`, a variável `exp` é declarada como `int` (32 bits). Com valores a partir de 1.000.000.000, `exp *= 10` passa de 10⁹ para 10¹⁰ e estoura. Com os dados do experimento (valores até 999.999.999) o estouro não acontece.

Uma versão anterior (`v1-cython-seq`, antiga pasta `TCC2/Cython Sequencial`) foi removida da estrutura atual e continua no histórico do git.
