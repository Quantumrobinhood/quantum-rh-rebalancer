.PHONY: test test-sol test-py test-web optimizer dashboard fmt

FORGE ?= $(HOME)/.foundry/bin/forge
PYTHON ?= optimizer/.venv/bin/python

test: test-sol test-py test-web

test-sol:
	$(FORGE) test -vv

test-py:
	cd optimizer && .venv/bin/pytest -q

test-web:
	optimizer/.venv/bin/pytest -q web/test_server.py

optimizer:
	cd optimizer && .venv/bin/python qaoa_optimizer.py --out payload.json

dashboard:
	optimizer/.venv/bin/python web/server.py --host 127.0.0.1 --port 43123

fmt:
	$(FORGE) fmt
