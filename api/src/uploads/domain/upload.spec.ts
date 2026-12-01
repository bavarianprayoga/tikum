import { CHAT_MEDIA_EXTENSIONS, ChatMediaPath } from './upload.js';

const ROOM = 'e4a20c2e-1b2c-4d3e-8f4a-5b6c7d8e9f0a';
const MESSAGE = '1b1e9b3a-0d6f-4f0e-9c8e-8b7e0b1c2d3e';
const NAME = '77aa0c2e-1b2c-4d3e-8f4a-5b6c7d8e9f0a';
const ALL = Object.values(CHAT_MEDIA_EXTENSIONS);

describe('ChatMediaPath', () => {
  it('names objects in the message folder by content type', () => {
    const path = ChatMediaPath.create(ROOM, MESSAGE, 'video/mp4');
    expect(path).toMatch(
      new RegExp(`^${ROOM}/${MESSAGE}/[0-9a-f-]{36}\\.mp4$`),
    );
    expect(ChatMediaPath.isIn(path, ROOM, MESSAGE, ALL)).toBe(true);
    expect(ChatMediaPath.isIn(path, ROOM, MESSAGE, ['jpg'])).toBe(false);
  });

  it('refuses paths outside the folder or not named by the API', () => {
    for (const path of [
      `${MESSAGE}/${ROOM}/${NAME}.jpg`,
      `${ROOM}/${NAME}.jpg`,
      `${ROOM}/${MESSAGE}/sub/${NAME}.jpg`,
      `${ROOM}/${MESSAGE}/../${MESSAGE}/${NAME}.jpg`,
      `${ROOM}/${MESSAGE}/${NAME}.gif`,
      `${ROOM}/${MESSAGE}/photo.jpg`,
      `${ROOM}/${MESSAGE}/${NAME}.jpg.mp4x`,
    ])
      expect(ChatMediaPath.isIn(path, ROOM, MESSAGE, ALL)).toBe(false);
    expect(
      ChatMediaPath.isIn(`${ROOM}/${MESSAGE}/${NAME}.webp`, ROOM, MESSAGE, ALL),
    ).toBe(true);
  });
});
