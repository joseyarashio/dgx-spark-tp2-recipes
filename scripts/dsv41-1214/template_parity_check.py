import json, copy, sys, glob, os
sys.path.insert(0, os.path.dirname(__file__))
import encoding as E
from jinja2.sandbox import ImmutableSandboxedEnvironment
def rx(m): raise Exception(m)
env = ImmutableSandboxedEnvironment(trim_blocks=True, lstrip_blocks=True)
env.globals['raise_exception'] = rx
env.filters['tojson'] = lambda x, **k: json.dumps(x, ensure_ascii=False, **{kk: v for kk, v in k.items() if kk in ('indent','separators','sort_keys')})
T = {n: env.from_string(open(os.path.join(os.path.dirname(__file__), n + '.jinja')).read()) for n in ('ours', 'official1214')}
tools = [{"type": "function", "function": {"name": "get_weather", "description": "w", "parameters": {"type": "object", "properties": {"city": {"type": "string"}}, "required": ["city"]}}}]
base = [{"role": "system", "content": "You are helpful."}, {"role": "user", "content": "你好，介紹台北"}]
multi = base + [{"role": "assistant", "content": "台北是首都。", "reasoning_content": "想一下"}, {"role": "user", "content": "再多說一點"}]
tool = [{"role": "system", "content": "You are helpful."}, {"role": "user", "content": "weather in Taipei?"}, {"role": "assistant", "content": "", "reasoning_content": "need tool", "tool_calls": [{"id": "c1", "type": "function", "function": {"name": "get_weather", "arguments": {"city": "Taipei"}}}]}, {"role": "tool", "tool_call_id": "c1", "content": "25C sunny"}]
cases = []
for name, msgs, tl in (("chat1", base, None), ("multi", multi, None), ("tool", tool, tools), ("tooldef", base, tools)):
    for think in (True, False):
        for eff in (None, "high", "max", 50):
            cases.append((name, msgs, tl, think, eff))
res = {k: [0, 0, []] for k in T}
for name, msgs, tl, think, eff in cases:
    m = copy.deepcopy(msgs)
    em = copy.deepcopy(m)
    if tl: em = [{"role": "system", "content": "", "tools": tl}] + em if em[0]["role"] != "system" else [dict(em[0], tools=tl)] + em[1:]
    kw = dict(thinking_mode="thinking" if think else "chat")
    if eff is not None: kw["reasoning_effort"] = eff
    try: ref = str(E.encode_messages(em, **kw))
    except Exception as e: ref = "ERR " + str(e)
    for k, t in T.items():
        jk = dict(messages=m, add_generation_prompt=True, enable_thinking=think)
        if tl: jk["tools"] = tl
        if eff is not None: jk["reasoning_effort"] = eff
        try: out = t.render(**jk)
        except Exception as e: out = "ERR " + str(e)
        ok = out == ref
        res[k][0 if ok else 1] += 1
        if not ok and len(res[k][2]) < 3: res[k][2].append((name, think, eff, ref[:160], out[:160]))
for k, v in res.items(): print(k, "match", v[0], "diff", v[1]); [print("   ", x) for x in v[2]]
