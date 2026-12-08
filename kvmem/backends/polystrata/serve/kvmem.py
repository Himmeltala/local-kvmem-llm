"""Exact frontend query spans for the opt-in KVMem worker."""
from __future__ import annotations

import copy
import uuid
from jinja2.exceptions import TemplateError


def enabled(engine=None, *, args=None) -> bool:
    if (getattr(engine, "info", {}) or {}).get("kvmem") in (1, "1"):
        return True
    try:
        if args is None:
            args = getattr(engine, "spawn", (None, []))[1]
        return int(args[args.index("--kvmem-budget") + 1]) > 0
    except (ValueError, IndexError, TypeError, AttributeError, KeyError):
        return False


def check_truncate_middle(value, *, engine=None, args=None) -> None:
    """KVMem keeps the original history and Query coordinates; token splicing is unsupported."""
    if value and (enabled(engine) or enabled(args=args)):
        raise ValueError("truncate_middle is not supported with KVMem; set it to false or remove it. "
                         "Shorten the conversation if it exceeds the logical context.")


def cache_owner(req):
    req = req or {}
    k = req.get("kvmem", {})
    if not isinstance(k, dict):
        raise ValueError("kvmem must be an object")
    conversation = k.get("conversation_id")
    if conversation is not None and (not isinstance(conversation, str) or not conversation or len(conversation.encode()) > 256):
        raise ValueError("kvmem.conversation_id must be a nonempty string of at most 256 UTF-8 bytes")
    aliases = []
    for name in ("prompt_cache_key", "promptCacheKey"):
        value = req.get(name)
        if value is not None and (not isinstance(value, str) or len(value.encode()) > 256):
            raise ValueError(name + " must be a string of at most 256 UTF-8 bytes")
        if value: aliases.append(value)
    if len(set(aliases)) > 1:
        raise ValueError("conflicting prompt cache keys")
    return conversation or (aliases[0] if aliases else "")


class Prompt(list):
    """Request-local metadata survives appended generation-control tokens."""
    def __init__(self, ids, query, owner="", canonical_end=-1):
        super().__init__(ids)
        self.kvmem_query = tuple(query)
        self.kvmem_owner = owner
        self.kvmem_canonical_end = canonical_end

    def __add__(self, tail):
        return Prompt(super().__add__(tail), self.kvmem_query, self.kvmem_owner, self.kvmem_canonical_end)

    def __getitem__(self, key):
        result = super().__getitem__(key)
        if isinstance(key, slice):
            first, last, step = key.indices(len(self))
            begin, end = self.kvmem_query
            canonical = self.kvmem_canonical_end if first == 0 and last >= self.kvmem_canonical_end else -1
            if step==1 and begin==end==0:
                return Prompt(result,(0,0),self.kvmem_owner,canonical)
            if step == 1 and first <= begin < end <= last:
                return Prompt(result, (begin - first, end - first), self.kvmem_owner,canonical)
        return result


def _common(a, b):
    i = 0
    while i < min(len(a), len(b)) and a[i] == b[i]:
        i += 1
    return i


def canonical_end(service, messages, tools, kwargs, original, ids, tokenize=None):
    """Prove the complete history rendering, not a user-selected Query span.

    Unknown templates/effort-control rewrites and boundary merges opt out.
    Gemma's generation-turn repair is deliberately not applied to history.
    """
    from .frontend import unmark_think_literals
    try:
        if getattr(service, 'effort_end', False):
            return -1
        preserve = ({'preserve_thinking': service.preserve_thinking} if getattr(service, 'client_reasoning_history', False)
                    else {'preserve_thinking': True} if getattr(service, 'preserve_thinking', False) else {})
        effort = kwargs.get('reasoning_effort')
        off = kwargs.get('enable_thinking') is False or str(effort or '').strip().lower() in ('off', 'none')
        options = {**getattr(service, 'template_tokens', {}), **preserve, **kwargs,
                   'enable_thinking': not off, 'add_generation_prompt': False}
        if off:
            options.pop('reasoning_effort', None)
        elif getattr(service, 'qwen4', False) and options.get('reasoning_effort') == 'medium':
            options['reasoning_effort'] = 'high'
        if (getattr(service, 'openai_tools', False) or getattr(service, 'call_format', '') in ('gemma', 'dsml')) and tools:
            tools = [{'type': 'function', 'function': tool} for tool in tools]
        history = service.template.render(messages, tools=tools, **options)
        if not history or not original.startswith(history):
            return -1
        if tokenize is None:
            text, plain = unmark_think_literals(history, service.literals)
            prefix = service.tok.encode(text, parse_special=True, plain=plain)
        else:
            prefix = tokenize(history)
        return len(prefix) if prefix and len(prefix) <= len(ids) and list(ids[:len(prefix)]) == prefix else -1
    except (TemplateError, TypeError, ValueError):
        return -1


def _bounds(service, original, first, last, ids, tokenize=None):
    from .frontend import unmark_think_literals
    if tokenize is None:
        def tokenize(text):
            plain_text, plain = unmark_think_literals(text, service.literals)
            return service.tok.encode(plain_text, parse_special=True, plain=plain)
    prefix = tokenize(original[:first])
    through = tokenize(original[:last])
    begin, end = _common(ids, prefix), _common(ids, through)
    if end < len(through):
        end += 1
    if not 0 <= begin < end <= len(ids):
        raise ValueError("the tokenizer cannot prove a nonempty KVMem query span")
    return begin, end


def resolve_query(service, messages, tools, kwargs, ids, spec):
    """Explicit, half-open last-user character or rendered-token range.

    Only query metadata changes: the actual rendered prompt and its token IDs
    remain identical. Character indices count Unicode code points, not bytes.
    """
    from .frontend import mark_think_literals
    if not messages or messages[-1].get("role")!="user":
        raise ValueError("tool/assistant continuation has no new user Query")
    if not isinstance(spec, dict):
        raise ValueError("kvmem_query must be a range object")
    if set(spec) == {"tokens"}:
        span = spec["tokens"]
        if not isinstance(span, list) or len(span) != 2 or any(type(x) is not int for x in span):
            raise ValueError("kvmem_query.tokens must be [begin, end] integer token indices")
        first, last = ids.kvmem_query
        if not first <= span[0] < span[1] <= last:
            raise ValueError("kvmem_query.tokens must be nonempty and within the last user message")
        return Prompt(ids, span, getattr(ids, 'kvmem_owner', ''), getattr(ids, 'kvmem_canonical_end', -1))
    if set(spec) != {"message", "start", "end"} or any(type(spec[k]) is not int for k in spec):
        raise ValueError("kvmem_query requires integer message/start/end, or a tokens range")
    user = next((i for i in range(len(messages)-1, -1, -1) if messages[i].get("role") == "user"), None)
    if spec["message"] != user:
        raise ValueError("kvmem_query.message must identify the last user message")
    content = messages[user].get("content")
    if not isinstance(content, str):
        raise ValueError("character query ranges require string user content; use tokens for text parts")
    start, end = spec["start"], spec["end"]
    if not 0 <= start < end <= len(content) or not content[start:end].strip():
        raise ValueError("kvmem_query character range is empty or outside the user content")
    keep_tool_wrap = not getattr(service, 'qwen4', False)
    marked, marked_tools, _ = mark_think_literals(messages, tools, service.literals, keep_tool_wrap=keep_tool_wrap)
    original = service.render_prompt(marked, marked_tools, kwargs)
    tag = uuid.uuid4().hex
    bm, em = f"\x01kvmem-begin-{tag}\x01", f"\x01kvmem-end-{tag}\x01"
    for trim in (False, True):
        body = content.strip() if trim else content
        left = len(content) - len(content.lstrip()) if trim else 0
        a, b = max(0, start-left), min(len(body), end-left)
        if a >= b:
            continue
        probe = copy.deepcopy(messages)
        probe[user]["content"] = body[:a] + bm + body[a:b] + em + body[b:]
        guarded, guarded_tools, _ = mark_think_literals(probe, tools, service.literals, keep_tool_wrap=keep_tool_wrap)
        rendered = service.render_prompt(guarded, guarded_tools, kwargs)
        if rendered.count(bm) != 1 or rendered.count(em) != 1:
            continue
        first, last = rendered.index(bm), rendered.index(em)-len(bm)
        if rendered.replace(bm, "", 1).replace(em, "", 1) != original:
            continue
        return Prompt(ids, _bounds(service, original, first, last, ids), getattr(ids, 'kvmem_owner', ''), getattr(ids, 'kvmem_canonical_end', -1))
    raise ValueError("the template cannot prove an unchanged explicit KVMem query; do not split literal control tags")


def encode(service, messages, tools, kwargs, history=None, limit=0):
    from .frontend import mark_think_literals, unmark_think_literals

    marked, marked_tools, _ = mark_think_literals(messages, tools, service.literals,
                                                  keep_tool_wrap=not getattr(service, 'qwen4', False))
    original = service.render_prompt(marked, marked_tools, kwargs)

    def tokenize(text):
        plain_text, plain = unmark_think_literals(text, service.literals)
        return service.tok.encode(plain_text, parse_special=True, plain=plain)

    if history is not None:
        tokenize = history.encoder(service, original, tokenize, limit)
    if messages and messages[-1].get("role")!="user":
        ids = tokenize(original)
        return Prompt(ids,(0,0),canonical_end=canonical_end(service,marked,marked_tools,kwargs,original,ids,tokenize))
    user = next((i for i in range(len(marked) - 1, -1, -1) if marked[i].get("role") == "user"), None)
    if user is None:
        raise ValueError("KVMem retrieval needs a user message")
    content = marked[user].get("content")
    if isinstance(content, list):
        text_parts = [i for i, part in enumerate(content) if part.get("text")]
        if not text_parts:
            raise ValueError("KVMem query needs text beside the image")
    elif not isinstance(content, str) or not content.strip():
        raise ValueError("KVMem query must contain text")

    tag = uuid.uuid4().hex
    begin_marker, end_marker = f"\x01kvmem-begin-{tag}\x01", f"\x01kvmem-end-{tag}\x01"
    rendered = None
    for trim in (False, True):
        probe = copy.deepcopy(marked)
        if isinstance(content, str):
            body = content.strip() if trim else content
            probe[user]["content"] = begin_marker + body + end_marker
        else:
            first, last = text_parts[0], text_parts[-1]
            probe[user]["content"][first]["text"] = begin_marker + probe[user]["content"][first]["text"]
            probe[user]["content"][last]["text"] += end_marker
        candidate = service.render_prompt(probe, marked_tools, kwargs)
        if candidate.count(begin_marker) != 1 or candidate.count(end_marker) != 1:
            continue
        first, last = candidate.index(begin_marker), candidate.index(end_marker)
        clean = candidate.replace(begin_marker, "", 1).replace(end_marker, "", 1)
        if clean == original and last > first + len(begin_marker):
            rendered = (first, last - len(begin_marker))
            break
    if rendered is None:
        raise ValueError("the chat template cannot prove an unchanged KVMem user-query span")

    ids = tokenize(original)
    # BPE can merge text on either side of a character boundary. Include the
    # boundary token that contains query text rather than changing the prompt.
    return Prompt(ids, _bounds(service, original, *rendered, ids, tokenize), canonical_end=canonical_end(service,marked,marked_tools,kwargs,original,ids,tokenize))
