"""Runs every tracker test. Run from the tracker folder: python tests/run_all.py

Each test file is a plain script that prints one line per check and exits with the number
of failures, so this just runs them one after another and adds up the result.
"""

import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
FILES = ["test_detector.py", "test_training.py", "test_benchmark.py", "test_extra_punches.py",
         "test_lifecycle.py"]

failed = 0
for name in FILES:
    print(f"\n== {name}")
    failed += subprocess.call([sys.executable, os.path.join(HERE, name)]) != 0
print(f"\n{len(FILES) - failed} of {len(FILES)} test files passed")
raise SystemExit(failed)
