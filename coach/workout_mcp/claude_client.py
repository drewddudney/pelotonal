"""Claude as the coach's model, through Anthropic's own Python library (`pip install anthropic`; the rest of this package
needs nothing beyond Python). Chosen with `model.provider: "anthropic"`. It takes the same requests and gives the same
ChatReply and ModelError as model_client.ModelClient, so nothing else here knows which model answers.

- The key comes from the settings (`api_key_file` or `api_key_env`), or, without one, from wherever Anthropic's library
  finds it (ANTHROPIC_API_KEY or an `ant auth login` sign-in).
- An answer's length limit leaves room for the model's own thinking, which counts against it.
- A request the model declines, or an answer that never matched its schema, is an error here, never half an answer.
"""
import json
import time

from .model_client import ChatReply, ModelError, _kind_for

THINKING_TOKENS = 8000
FALLBACK_BETA = 'server-side-fallback-2026-07-01'
FALLBACK_MODELS = ('claude-fable-5-2', 'claude-fable-5-1', 'claude-opus-5', 'claude-sonnet-5-5', 'claude-sonnet-5-6')
# What the API's strict JSON does not take. Every limit is applied again to the answer by the code that asked for it.
UNSUPPORTED = ('minLength', 'maxLength', 'minItems', 'maxItems', 'uniqueItems', 'minimum', 'maximum',
               'exclusiveMinimum', 'exclusiveMaximum', 'multipleOf', 'pattern', 'title', 'examples', 'default', '$schema')
STOPS = {'end_turn': 'stop', 'stop_sequence': 'stop', 'tool_use': 'tool_calls', 'max_tokens': 'length'}


def plain_schema(schema, names=False):
    """`schema` without the limits above. `names`: this object holds property names, which may be called anything."""
    if isinstance(schema, dict):
        return {k: plain_schema(v, names=not names and k in ('properties', '$defs')) for k, v in schema.items()
                if names or k not in UNSUPPORTED}
    if isinstance(schema, list):
        return [plain_schema(x) for x in schema]
    return schema


class ClaudeClient:
    def __init__(self, model_settings, api_key, log, client=None):
        self.cfg = model_settings
        self.log = log
        self.spoken = {}              # first tool call id -> the whole answer it came in, sent back as it was
        if client is None:
            import anthropic
            options = {'max_retries': 1}
            if api_key:
                options['api_key'] = api_key
            if model_settings.base_url:
                options['base_url'] = model_settings.base_url
            client = anthropic.Anthropic(**options)
        self.client = client

    # ------------------------------------------------------------------------------------------ readiness
    def health(self):
        return None

    def load(self):
        return False

    def list_models(self):
        self._call(lambda c: c.models.retrieve(self.cfg.model), 30.0, 'models')    # 404 for a model that isn't there
        return [self.cfg.model]

    # ------------------------------------------------------------------------------------------ chat
    def chat(self, payload, timeout=None):
        started = time.monotonic()
        answer = self._call(lambda c: c.beta.messages.create(**self.request(payload)),
                            float(timeout or self.cfg.request_timeout_s), 'chat')
        if answer.stop_reason not in STOPS:
            raise ModelError('bad_reply', 'the model gave no usable answer (%s)' % answer.stop_reason)
        reply = ChatReply()
        reply.elapsed_ms = (time.monotonic() - started) * 1000
        reply.finish_reason = STOPS[answer.stop_reason]
        texts = [b.text for b in answer.content if b.type == 'text']
        # With a schema the last text block is the JSON.
        reply.content = (texts[-1] if texts else '') if payload.get('response_format') else ''.join(texts)
        if answer.stop_reason == 'tool_use':
            reply.tool_calls = [{'id': b.id, 'name': b.name, 'arguments': json.dumps(b.input)}
                                for b in answer.content if b.type == 'tool_use']
            if reply.tool_calls:
                self.spoken = {reply.tool_calls[0]['id']: answer.content, **dict(list(self.spoken.items())[-40:])}
        usage = answer.usage
        reply.prompt_tokens = (usage.input_tokens or 0) + (getattr(usage, 'cache_read_input_tokens', 0) or 0)
        reply.completion_tokens = usage.output_tokens or 0
        return reply

    def request(self, payload):
        """The Messages API request for a chat-completions `payload`."""
        system, messages = [], []
        for message in payload['messages']:
            role = message['role']
            if role == 'system':
                system.append(message['content'])
                continue
            if role == 'tool':
                part = {'type': 'tool_result', 'tool_use_id': message['tool_call_id'], 'content': message['content']}
                if messages and messages[-1]['role'] == 'user' and isinstance(messages[-1]['content'], list):
                    messages[-1]['content'].append(part)      # all results of one answer go back together
                else:
                    messages.append({'role': 'user', 'content': [part]})
                continue
            calls = message.get('tool_calls') or []
            if calls:
                content = self.spoken.get(calls[0]['id']) or [
                    {'type': 'tool_use', 'id': c['id'], 'name': c['function']['name'],
                     'input': json.loads(c['function']['arguments'] or '{}')} for c in calls]
                messages.append({'role': 'assistant', 'content': content})
            else:
                messages.append({'role': role, 'content': message['content']})
        out = {'model': self.cfg.model, 'max_tokens': payload['max_tokens'] + THINKING_TOKENS, 'messages': messages}
        output = {} if self.cfg.effort == 'default' else {'effort': self.cfg.effort}
        if self.cfg.model.startswith(FALLBACK_MODELS):        # another Claude answers what this one declines
            out.update(betas=[FALLBACK_BETA], fallbacks='default')
        if system:
            out['system'] = '\n\n'.join(system)
        if payload.get('tools'):
            out['tools'] = [{'name': t['function']['name'], 'description': t['function'].get('description') or '',
                             'input_schema': t['function']['parameters']} for t in payload['tools']]
        wanted = payload.get('response_format') or {}
        if wanted.get('type') == 'json_schema':
            output['format'] = {'type': 'json_schema', 'schema': plain_schema(wanted['json_schema']['schema'])}
        if output:
            out['output_config'] = output
        return dict(out, **(self.cfg.extra_body or {}))

    def _call(self, run, timeout, label):
        import anthropic
        try:
            return run(self.client.with_options(timeout=timeout))
        except anthropic.APITimeoutError:
            raise ModelError('timeout', 'the model did not answer within %.0f s' % timeout)
        except anthropic.APIStatusError as error:
            kind = _kind_for(error.status_code)
            self.log.info('model %s HTTP %d (%s)' % (label, error.status_code, kind))
            raise ModelError(kind, 'the model server answered HTTP %d' % error.status_code, error.status_code, error.message)
        except anthropic.APIConnectionError as error:
            raise ModelError('unreachable', 'the model server is not reachable (%s)' % type(error).__name__)
        except anthropic.AnthropicError as error:             # no key and no sign-in, for example
            raise ModelError('auth', 'the model could not be asked (%s)' % type(error).__name__)
