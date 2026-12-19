"""Builds data/words.txt and data/vectors.bin, with which the bot understands words. Needs numpy, and:

- numberbatch-en-19.08.txt.gz from https://github.com/commonsense/conceptnet-numberbatch (CC BY-SA 4.0)
- glove-wiki-gigaword-100.gz from https://github.com/RaRe-Technologies/gensim-data (PDDL), only for which words are common

Run: python3 scripts/build_word_vectors.py numberbatch-en-19.08.txt.gz glove-wiki-gigaword-100.gz
"""
import gzip
import itertools
import sys
from pathlib import Path

import numpy as np

SIZE = 64
OUT = Path(__file__).resolve().parent.parent / 'data'

with gzip.open(sys.argv[2], 'rt', encoding='utf8') as file:
    common = [line.split(' ', 1)[0] for line in itertools.islice(file, 1, 120_001)]
words, parts = set(common), set(common[:8_000])
names, rows = [], []
with gzip.open(sys.argv[1], 'rt', encoding='utf8') as file:
    next(file)
    for line in file:
        name, *values = line.rstrip().split(' ')
        pieces = name.split('_')
        if name in words or (2 <= len(pieces) <= 3 and all(piece in parts for piece in pieces)):
            names.append(name)
            rows.append(np.array(values, np.float32))
matrix = np.stack(rows)
matrix /= np.linalg.norm(matrix, axis=1, keepdims=True)
# The directions that matter most, as small whole numbers.
sample = matrix[np.random.default_rng(0).choice(len(matrix), 20_000)]
_, _, directions = np.linalg.svd(sample, full_matrices=False)
small = matrix @ directions[:SIZE].T
small /= np.linalg.norm(small, axis=1, keepdims=True)
OUT.mkdir(exist_ok=True)
(OUT / 'words.txt').write_text('\n'.join(names), encoding='utf8')
(OUT / 'vectors.bin').write_bytes(np.clip(np.round(small * 300), -127, 127).astype(np.int8).tobytes())
print(len(names), 'words')
