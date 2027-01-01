import { digest } from '../managed.mjs';
import { processTask } from './task.mjs';

const codes = new Set(['HASH','INPUT_SIZE','POLICY','RESULT_EXISTS','CLAIM_WITHOUT_RESULT']);

export async function deliverMessage(message, store, generate, acknowledge, log) {
  const valid = typeof message.messageText === 'string' && /^[a-f0-9]{64}$/.test(message.messageText);
  const id = valid ? message.messageText : digest(String(message.messageId));
  const emit = status => log({id,status});
  emit('RECEIVED');
  let failure = 'STORAGE_ERROR';
  try {
    if (!valid || message.dequeueCount > 2) {
      const status = valid ? 'EXHAUSTED' : 'INVALID_MESSAGE';
      // Conditional create also makes retries after a lost acknowledgement safe.
      await store.create('failures/' + id + '.json',JSON.stringify({id,status}));
      emit(status);
    } else {
      const status = await processTask(id,store,generate);
      if (status === 'DUPLICATE' && !await store.exists(id + '.json'))
        throw Error('CLAIM_WITHOUT_RESULT');
      emit(status);
    }
    failure = 'ACK_ERROR';
    await acknowledge();
  } catch (error) {
    const code = codes.has(error?.message) ? error.message :
      error instanceof SyntaxError ? 'INVALID_JSON' : failure;
    emit(code);
    throw Error(code);
  }
}
