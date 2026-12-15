#!/usr/bin/env python3
"""Conformidade do contrato gateway <-> app iOS.

Roda contra um Hermes API server real (porta 8642) e confere, campo por campo,
os tipos que os modelos Codable do app esperam. Cria uma sessao de teste e a
apaga no final.

Uso:
  python3 tools/conformance.py                      # chat curto
  python3 tools/conformance.py --stop-test          # inclui interromper um run
  HERMES_BASE=... API_SERVER_KEY=... python3 tools/conformance.py
"""
import argparse
import json
import os
import socket
import sys
import time
import urllib.error
import urllib.request

FAILS = []
PASSES = 0


def check(cond, label, detail=""):
    global PASSES
    if cond:
        PASSES += 1
        print(f"PASS  {label}")
    else:
        FAILS.append(label)
        print(f"FAIL  {label}  {detail}")


def load_key():
    key = os.environ.get("API_SERVER_KEY")
    if key:
        return key
    home = os.environ.get("HERMES_HOME", os.path.expanduser("~/.hermes"))
    env_path = os.path.join(home, ".env")
    if os.path.exists(env_path):
        for line in open(env_path, encoding="utf-8"):
            if line.startswith("API_SERVER_KEY="):
                return line.split("=", 1)[1].strip().strip('"').strip("'")
    return None


class Client:
    def __init__(self, base, key):
        self.base = base.rstrip("/")
        self.key = key

    def request(self, method, path, body=None, stream=False, timeout=300, headers=None):
        data = json.dumps(body).encode() if body is not None else None
        h = {"Authorization": f"Bearer {self.key}"}
        if data is not None:
            h["Content-Type"] = "application/json"
        if stream:
            h["Accept"] = "text/event-stream"
        if headers:
            h.update(headers)
        req = urllib.request.Request(self.base + path, data=data, headers=h, method=method)
        return urllib.request.urlopen(req, timeout=timeout)

    def json(self, method, path, body=None, timeout=60, headers=None):
        try:
            resp = self.request(method, path, body, timeout=timeout, headers=headers)
            raw = resp.read()
            return resp.status, json.loads(raw) if raw[:1] in (b"{", b"[") else None, raw
        except urllib.error.HTTPError as exc:
            raw = exc.read()
            try:
                parsed = json.loads(raw)
            except Exception:
                parsed = None
            return exc.code, parsed, raw


def is_str(v):
    return isinstance(v, str)


def is_opt_str(v):
    return v is None or isinstance(v, str)


def is_int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def is_opt_int(v):
    return v is None or is_int(v)


def is_num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def is_opt_num(v):
    return v is None or is_num(v)


def is_opt_bool(v):
    return v is None or isinstance(v, bool)


def check_session_row(row, where):
    problems = []
    expected = {
        "id": is_str, "source": is_opt_str, "model": is_opt_str, "title": is_opt_str,
        "started_at": is_opt_num, "ended_at": is_opt_num, "end_reason": is_opt_str,
        "message_count": is_opt_int, "tool_call_count": is_opt_int,
        "input_tokens": is_opt_int, "output_tokens": is_opt_int,
        "estimated_cost_usd": is_opt_num, "last_active": is_opt_num,
        "preview": is_opt_str, "pinned": is_opt_bool, "archived": is_opt_bool,
        "hidden": is_opt_bool, "has_system_prompt": is_opt_bool,
        "is_internal_child": is_opt_bool,
    }
    for key, valid in expected.items():
        if key in row and not valid(row[key]):
            problems.append(f"{key}={row[key]!r}")
    if "id" not in row:
        problems.append("sem id")
    if not is_int(row.get("message_count", 0)):
        problems.append(f"message_count={row.get('message_count')!r}")
    check(not problems, f"session row ({where}) campos do Codable", ", ".join(problems))


def check_message_row(row, where):
    problems = []
    if not is_opt_int(row.get("id")):
        problems.append(f"id={row.get('id')!r}")
    if not is_str(row.get("role")):
        problems.append(f"role={row.get('role')!r}")
    content = row.get("content")
    if not (content is None or isinstance(content, str) or isinstance(content, list)):
        problems.append(f"content={type(content).__name__}")
    for key in ("tool_call_id", "tool_name", "finish_reason", "reasoning", "display_kind"):
        if key in row and not is_opt_str(row[key]):
            problems.append(f"{key}={row[key]!r}")
    if "tool_calls" in row and row["tool_calls"] is not None:
        tcs = row["tool_calls"]
        if not isinstance(tcs, list):
            problems.append("tool_calls nao e lista")
        else:
            for tc in tcs:
                fn = (tc or {}).get("function") or {}
                if not isinstance(fn.get("name"), str):
                    problems.append("tool_call sem function.name")
                if "arguments" in fn and not isinstance(fn["arguments"], str):
                    problems.append("function.arguments nao e string")
    check(not problems, f"message row ({where}) campos do Codable", ", ".join(problems))




def read_frames(resp, limit=None, timeout_s=90):
    """Le frames SSE (id, event, payload) ate limit ou EOF e fecha a conexao."""
    frames = []
    ev_id, ev_name, data_lines = None, None, []
    t0 = time.time()
    for raw in resp:
        line = raw.decode("utf-8", "replace").rstrip("\r\n")
        if line.startswith("id:"):
            try:
                ev_id = int(line.split(":", 1)[1].strip())
            except ValueError:
                pass
        elif line.startswith("event:"):
            ev_name = line.split(":", 1)[1].strip()
        elif line.startswith("data:"):
            data_lines.append(line.split(":", 1)[1].strip())
        elif line == "":
            if data_lines:
                try:
                    obj = json.loads("\n".join(data_lines))
                except Exception:
                    obj = None
                frames.append((ev_id, ev_name, obj))
                if limit and len(frames) >= limit:
                    break
            ev_id, ev_name, data_lines = None, None, []
        if time.time() - t0 > timeout_s:
            break
    try:
        resp.close()
    except Exception:
        pass
    return frames

def parse_stream(resp):
    events = []
    event = None
    data_lines = []
    t0 = time.time()
    for raw in resp:
        line = raw.decode("utf-8", "replace").rstrip("\r\n")
        if line.startswith("event:"):
            event = line.split(":", 1)[1].strip()
        elif line.startswith("data:"):
            data_lines.append(line.split(":", 1)[1].strip())
        elif line == "":
            if data_lines:
                payload = "\n".join(data_lines)
                try:
                    events.append((event, json.loads(payload), time.time() - t0))
                except Exception:
                    events.append((event, None, time.time() - t0))
            event, data_lines = None, []
    return events


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--stop-test", action="store_true")
    ap.add_argument("--keep", action="store_true", help="nao apaga a sessao de teste")
    args = ap.parse_args()

    base = os.environ.get("HERMES_BASE", "http://127.0.0.1:8642")
    key = load_key()
    if not key:
        print("API_SERVER_KEY ausente (env ou ~/.hermes/.env)")
        return 2
    c = Client(base, key)
    print(f"base={base} keylen={len(key)}")
    created_id = None
    try:
        # 1. health
        st, body, _ = c.json("GET", "/health")
        check(st == 200 and isinstance(body, dict) and body.get("status") == "ok",
              "GET /health 200 status=ok", f"status={st} body={body}")
        print(f"      versao do servidor: {body.get('version') if isinstance(body, dict) else '?'}")

        # 2. auth required
        req = urllib.request.Request(base + "/api/sessions")
        try:
            urllib.request.urlopen(req, timeout=15)
            unauth = 200
        except urllib.error.HTTPError as exc:
            unauth = exc.code
        check(unauth == 401, "GET /api/sessions sem chave -> 401", f"status={unauth}")

        # 3. capabilities
        st, caps, _ = c.json("GET", "/v1/capabilities")
        feats = (caps or {}).get("features", {})
        needed = ["session_chat_streaming", "session_resources", "session_fork", "session_model_lock",
                  "tool_progress_events", "approval_events", "run_stop", "run_approval_response",
                  "reasoning_streaming", "model_options"]
        missing = [f for f in needed if feats.get(f) is not True]
        check(st == 200 and not missing, "GET /v1/capabilities features usados pelo app", f"faltando={missing}")

        # 4. models
        st, models, _ = c.json("GET", "/v1/models")
        mdata = (models or {}).get("data", [])
        check(st == 200 and isinstance(models, dict) and isinstance(models.get("object"), str)
              and isinstance(mdata, list) and len(mdata) > 0 and is_str(mdata[0].get("id")),
              "GET /v1/models shape", f"status={st}")

        # 5. model options
        st, opts, _ = c.json("GET", "/api/model/options")
        providers = (opts or {}).get("providers", [])
        ok = (st == 200 and isinstance(opts, dict) and isinstance(providers, list)
              and is_opt_str(opts.get("model")) and is_opt_str(opts.get("provider")))
        bad_prov = []
        for p in providers[:80]:
            if not isinstance(p, dict):
                bad_prov.append("provider nao-dict")
                continue
            if not is_str(p.get("slug")):
                bad_prov.append(f"slug={p.get('slug')!r}")
            if not (isinstance(p.get("models"), list) or p.get("models") is None):
                bad_prov.append(f"{p.get('slug')}.models={type(p.get('models')).__name__}")
        check(ok and not bad_prov, "GET /api/model/options shape", f"status={st} problemas={bad_prov[:5]}")
        print(f"      model atual: {opts.get('provider')}/{opts.get('model')} providers={len(providers)}")
        current_model = opts.get("model")
        current_provider = opts.get("provider")

        # 6. sessions page
        st, page, _ = c.json("GET", "/api/sessions?limit=10&offset=0")
        ok = (st == 200 and isinstance(page, dict) and isinstance(page.get("data"), list)
              and isinstance(page.get("has_more"), bool))
        check(ok, "GET /api/sessions page shape", f"status={st}")
        if ok and page["data"]:
            check_session_row(page["data"][0], "lista")

        # 7. create test session
        st, created, raw = c.json("POST", "/api/sessions", {"title": "ios-conformance"})
        check(st == 201 and isinstance(created, dict) and isinstance(created.get("session"), dict)
              and is_str(created["session"].get("id")),
              "POST /api/sessions cria sessao", f"status={st} raw={raw[:200]!r}")
        if not (st == 201 and created and created.get("session")):
            return 1
        created_id = created["session"]["id"]
        sid = created_id
        print(f"      sessao de teste: {sid}")
        check(created["session"].get("title") == "ios-conformance"
              and created["session"].get("message_count") == 0,
              "sessao criada tem titulo e 0 mensagens")
        check_session_row(created["session"], "criada")

        # 8. patch (pin)
        st, patched, _ = c.json("PATCH", f"/api/sessions/{sid}", {"pinned": True, "title": "ios-conformance-2"})
        check(st == 200 and isinstance(patched, dict) and (patched.get("session") or {}).get("pinned") is True,
              "PATCH /api/sessions/{id} pinned+title", f"status={st}")
        st, _, _ = c.json("PATCH", f"/api/sessions/{sid}", {"campo_invalido": 1})
        check(st == 400, "PATCH campo desconhecido -> 400", f"status={st}")

        # 9. empty messages
        st, msgs, _ = c.json("GET", f"/api/sessions/{sid}/messages")
        check(st == 200 and isinstance(msgs, dict) and msgs.get("data") == [],
              "GET messages de sessao nova -> lista vazia", f"status={st}")

        # 10. model lock
        if current_model and current_provider:
            st, lock, _ = c.json("POST", f"/api/sessions/{sid}/model",
                                 {"provider": current_provider, "model": current_model})
            rt = (lock or {}).get("runtime", {})
            check(st == 200 and isinstance(lock, dict) and is_str(rt.get("model")) and is_str(rt.get("provider")),
                  "POST /api/sessions/{id}/model lock", f"status={st} body={lock}")
        else:
            print("SKIP  model lock (servidor nao informou provider/model atual)")

        # 11. stream turn
        body = {"message": "Responda apenas com a palavra OK"}
        resp = c.request("POST", f"/api/sessions/{sid}/chat/stream", body, stream=True)
        check(resp.status == 200 and "text/event-stream" in (resp.headers.get("Content-Type") or ""),
              "POST chat/stream abre SSE", f"status={resp.status} ctype={resp.headers.get('Content-Type')}")
        events = parse_stream(resp)
        names = [e[0] for e in events]
        print(f"      eventos: {names}")
        by_name = {}
        for name, payload, _ in events:
            by_name.setdefault(name, []).append(payload)
        check("run.started" in by_name and isinstance(by_name["run.started"][0], dict),
              "evento run.started com payload JSON")
        started = (by_name.get("message.started") or [None])[0] or {}
        run_id = started.get("run_id")
        check(is_str(run_id), "evento message.started traz run_id", f"payload={started}")
        deltas = by_name.get("assistant.delta") or []
        check(len(deltas) > 0 and all(is_str((d or {}).get("delta")) for d in deltas),
              "eventos assistant.delta com delta string", f"n={len(deltas)}")
        completed = (by_name.get("assistant.completed") or [None])[0] or {}
        check(is_str(completed.get("content")) and completed.get("content").strip() != "",
              "assistant.completed.content nao vazio", f"content={completed.get('content')!r}")
        rcomp = (by_name.get("run.completed") or [None])[0] or {}
        check(rcomp.get("completed") is True, "run.completed.completed == true", f"payload keys={list(rcomp.keys())}")
        check("done" in by_name, "evento done fecha o stream")
        # tipos de tool/approval quando aparecem
        for tool_name, tool_payload, _ in events:
            if tool_name in ("tool.started", "tool.completed", "tool.failed", "tool.progress") and tool_payload:
                tool_ok = is_opt_str(tool_payload.get("tool_name")) and is_opt_str(tool_payload.get("preview"))
                check(tool_ok, f"payload {tool_name} segue contrato", f"{tool_payload}")
        # runtime
        rt = completed.get("runtime") or {}
        check(is_opt_str(rt.get("provider")) and is_opt_str(rt.get("model")),
              "runtime provider/model strings no assistant.completed", f"runtime={rt}")
        print(f"      resposta: {completed.get('content')!r} ({len(events)} eventos)")

        # 12. messages after turn
        st, msgs, _ = c.json("GET", f"/api/sessions/{sid}/messages")
        data = (msgs or {}).get("data", [])
        check(st == 200 and len(data) >= 2, "GET messages apos turno >= 2", f"status={st} n={len(data)}")
        for i, row in enumerate(data):
            check_message_row(row, f"pos-turno {i}")
        roles = [r.get("role") for r in data]
        check("user" in roles and "assistant" in roles, "transcrito tem user e assistant", f"roles={roles}")
        pg = (msgs or {}).get("pagination", {})
        check(is_opt_int(pg.get("limit")) and is_opt_int(pg.get("returned")),
              "pagination com limit/returned", f"pagination={pg}")

        # 13. paginacao consistente em sessao existente (somente leitura)
        if ok and page.get("data"):
            big = max(page["data"], key=lambda s: s.get("message_count") or 0)
            if (big.get("message_count") or 0) >= 12:
                st, p0, _ = c.json("GET", f"/api/sessions/{big['id']}/messages?limit=5&offset=0&order=latest")
                st2, p1, _ = c.json("GET", f"/api/sessions/{big['id']}/messages?limit=5&offset=5&order=latest")
                d0 = (p0 or {}).get("data", [])
                d1 = (p1 or {}).get("data", [])
                def ts(rows):
                    return [r.get("timestamp") or 0 for r in rows]
                ordered = (len(d0) == 5 and len(d1) == 5
                           and ts(d0) == sorted(ts(d0))
                           and ts(d1) == sorted(ts(d1))
                           and max(ts(d1)) <= min(ts(d0)))
                check(ordered, "offset=0 e offset=5 (order=latest) sao blocos contiguos e ordenados",
                      f"d0={ts(d0)} d1={ts(d1)}")

        # 14. run ja concluido: stop devolve status terminal
        if run_id:
            st, stop, _ = c.json("POST", f"/v1/runs/{run_id}/stop")
            check(st == 200 and isinstance(stop, dict), "POST /v1/runs/{id}/stop em run concluido -> 200", f"status={st} body={stop}")
        st, err, _ = c.json("POST", "/v1/runs/run_inexistente/stop")
        check(st in (404, 409) and isinstance(err, dict), "stop de run inexistente -> 404/409", f"status={st}")

        # 15. stop real (opcional)
        if args.stop_test:
            resp = c.request("POST", f"/api/sessions/{sid}/chat/stream",
                             {"message": "Execute o comando de terminal: sleep 40"}, stream=True)
            events2 = []
            stop_run = None
            t0 = time.time()
            event, data_lines = None, []
            stopped = False
            for raw in resp:
                line = raw.decode("utf-8", "replace").rstrip("\r\n")
                if line.startswith("event:"):
                    event = line.split(":", 1)[1].strip()
                elif line.startswith("data:"):
                    data_lines.append(line.split(":", 1)[1].strip())
                elif line == "":
                    if data_lines:
                        try:
                            payload = json.loads("\n".join(data_lines))
                        except Exception:
                            payload = None
                        events2.append((event, payload))
                        if event == "message.started" and isinstance(payload, dict):
                            stop_run = payload.get("run_id")
                        if stop_run and not stopped and time.time() - t0 > 2.0:
                            st, stop_body, _ = c.json("POST", f"/v1/runs/{stop_run}/stop")
                            print(f"      stop em run {stop_run} -> {st} {stop_body}")
                            stopped = True
                    event, data_lines = None, []
                if stopped and any(e[0] in ("run.cancelled", "run.completed", "run.failed") for e in events2):
                    # drena alguns frames restantes e sai
                    if any(e[0] == "done" for e in events2):
                        break
            names2 = [e[0] for e in events2]
            print(f"      eventos do stop: {names2}")
            check(stopped, "stop real enviado")
            terminal = [n for n in names2 if n in ("run.cancelled", "run.completed", "run.failed")]
            check(len(terminal) > 0, "stream termina com evento run.* terminal apos stop", f"{names2}")
            check("done" in names2, "stream de stop emite done", f"{names2}")

        # 15b. runs duraveis (/v1/runs): sobrevivem a queda do cliente e tem replay
        st, acc, _ = c.json("POST", "/v1/runs", {"input": "Responda apenas: RUN-OK", "session_id": sid})
        check(st == 202 and isinstance(acc, dict) and is_str(acc.get("run_id")),
              "POST /v1/runs devolve 202 com run_id", f"status={st} body={acc}")
        if st == 202 and isinstance(acc, dict) and is_str(acc.get("run_id")):
            rrid = acc["run_id"]
            resp1 = c.request("GET", f"/v1/runs/{rrid}/events", stream=True, timeout=60)
            f1 = read_frames(resp1, limit=1)
            first_obj = f1[0][2] if f1 else None
            check(len(f1) == 1 and isinstance(first_obj, dict) and is_int(first_obj.get("seq"))
                  and is_str(first_obj.get("event")),
                  "GET /v1/runs/{id}/events emite frames SSE com seq", f"f1={f1[:1]}")
            last_seq = first_obj.get("seq") if isinstance(first_obj, dict) else None
            time.sleep(1.0)
            hdr = {"Last-Event-ID": str(last_seq)} if last_seq is not None else None
            resp2 = c.request("GET", f"/v1/runs/{rrid}/events", stream=True, timeout=120, headers=hdr)
            f2 = read_frames(resp2, timeout_s=120)
            payloads = [o for _, _, o in f2 if isinstance(o, dict)]
            seqs = [o.get("seq") for o in payloads if is_int(o.get("seq"))]
            check(bool(seqs) and last_seq is not None and min(seqs) > last_seq,
                  "reconexao com Last-Event-ID so recebe seq > last_seq",
                  f"last={last_seq} primeiros={seqs[:6]}")
            names2 = [o.get("event") for o in payloads]
            check("run.completed" in names2, "replay + ao vivo chega em run.completed", f"eventos={names2[-6:]}")
            comp = [o for o in payloads if o.get("event") == "run.completed"]
            check(bool(comp) and is_str(comp[-1].get("output")) and comp[-1]["output"].strip() != "",
                  "run.completed traz output nao vazio", f"output={comp[-1].get('output') if comp else None!r}")
            st, run, _ = c.json("GET", f"/v1/runs/{rrid}")
            check(st == 200 and isinstance(run, dict) and run.get("status") == "completed" and is_str(run.get("output")),
                  "GET /v1/runs/{id} status completed com output",
                  f"status={st} {({k: run.get(k) for k in ('status', 'output')} if isinstance(run, dict) else run)}")
            st, msgs2, _ = c.json("GET", f"/api/sessions/{sid}/messages")
            texts = [m.get("content") or "" for m in (msgs2 or {}).get("data", [])]
            check(any("RUN-OK" in t for t in texts), "run grava user+assistant na sessao", f"n={len(texts)}")
            idem = {"Idempotency-Key": "ios-conformance-idem-1"}
            st, i1, _ = c.json("POST", "/v1/runs", {"input": "Responda apenas: IDEM", "session_id": sid}, headers=idem)
            st2, i2, _ = c.json("POST", "/v1/runs", {"input": "Responda apenas: IDEM", "session_id": sid}, headers=idem)
            check(st == 202 and st2 == 202 and isinstance(i1, dict) and isinstance(i2, dict)
                  and i1.get("run_id") == i2.get("run_id") and i2.get("replayed") is True,
                  "Idempotency-Key devolve o mesmo run (replayed=true)", f"{i1} / {i2}")
            if isinstance(i2, dict) and is_str(i2.get("run_id")):
                rr = None
                for _ in range(90):
                    time.sleep(1)
                    _, rr, _ = c.json("GET", f"/v1/runs/{i2['run_id']}")
                    if isinstance(rr, dict) and rr.get("status") in ("completed", "failed", "cancelled", "interrupted"):
                        break
                check(isinstance(rr, dict) and rr.get("status") == "completed",
                      "run com idempotencia concluiu antes de apagar a sessao",
                      f"{rr.get('status') if isinstance(rr, dict) else rr}")

        # 16. fork
        st, forked, _ = c.json("POST", f"/api/sessions/{sid}/fork", {})
        check(st in (200, 201) and isinstance(forked, dict), "POST /api/sessions/{id}/fork", f"status={st} body={str(forked)[:160]}")
        fork_id = None
        if isinstance(forked, dict):
            fork_id = (forked.get("session") or {}).get("id") or forked.get("id") or forked.get("session_id")
            if is_str(fork_id):
                c.json("DELETE", f"/api/sessions/{fork_id}")

        # 17. cleanup
        if not args.keep:
            st, deleted, _ = c.json("DELETE", f"/api/sessions/{sid}")
            check(st == 200 and isinstance(deleted, dict) and deleted.get("deleted") is True,
                  "DELETE /api/sessions/{id}", f"status={st} body={deleted}")
            st, _, _ = c.json("GET", f"/api/sessions/{sid}")
            check(st == 404, "GET sessao apagada -> 404", f"status={st}")
            created_id = None

    finally:
        if created_id and not args.keep:
            c.json("DELETE", f"/api/sessions/{created_id}")

    print()
    print(f"RESULTADO: {PASSES} PASS, {len(FAILS)} FAIL")
    if FAILS:
        for f in FAILS:
            print("  -", f)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
