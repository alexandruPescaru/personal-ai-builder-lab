import { ManagedIdentityCredential } from '@azure/identity';
import { BlobServiceClient } from '@azure/storage-blob';
import { QueueClient } from '@azure/storage-queue';
import { generateEdits } from '../managed.mjs';
import { processTask } from './task.mjs';

async function main() {
  const credential = new ManagedIdentityCredential({clientId:process.env.WORKER_CLIENT_ID});
  const account = process.env.STORAGE_ACCOUNT;
  const blobs = new BlobServiceClient('https://' + account + '.blob.core.windows.net',credential);
  const queue = new QueueClient('https://' + account + '.queue.core.windows.net/codex-requests',credential);
  const store = {
    async read(name) {
      const blob = blobs.getContainerClient('codex-input').getBlobClient(name);
      const { contentLength, etag } = await blob.getProperties();
      if (!(contentLength > 0 && contentLength <= 64000)) throw Error('INPUT_SIZE');
      return (await blob.downloadToBuffer(0,contentLength,{ conditions:{ ifMatch:etag } })).toString();
    },
    async create(name,data) {
      const blob = blobs.getContainerClient('codex-output').getBlockBlobClient(name);
      try {
        await blob.upload(data,Buffer.byteLength(data),{conditions:{ifNoneMatch:'*'}});
        return true;
      } catch (e) {
        if (e.code === 'BlobAlreadyExists' || e.code === 'ConditionNotMet') return false;
        throw e;
      }
    },
  };
  const [message] = (await queue.receiveMessages({numberOfMessages:1, visibilityTimeout:360})).receivedMessageItems;
  if (!message) return;
  const id = message.messageText;
  if (/^[a-f0-9]{64}$/.test(id) && message.dequeueCount <= 2) {
    const status = await processTask(id,store,(task,source) => generateEdits(task,source,true));
    console.log(JSON.stringify({id,status}));
  } else console.error('INVALID_OR_EXHAUSTED');
  await queue.deleteMessage(message.messageId,message.popReceipt);
}
main().catch(() => { console.error('WORKER_FAILED'); process.exitCode = 1; });
