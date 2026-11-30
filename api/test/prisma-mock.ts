/* A hand-rolled Prisma stand-in so unit tests never need a database. */
const model = () => ({
  findUnique: jest.fn(),
  findFirst: jest.fn(),
  findMany: jest.fn(),
  count: jest.fn(),
  create: jest.fn(),
  update: jest.fn(),
  upsert: jest.fn(),
  delete: jest.fn(),
  deleteMany: jest.fn(),
});

export const prismaMock = {
  user: model(),
  follow: model(),
  article: model(),
  tag: model(),
  favorite: model(),
  comment: model(),
  $queryRaw: jest.fn(),
  $transaction: jest.fn((ops: Promise<unknown>[]) => Promise.all(ops)),
};

jest.mock('../src/lib/db', () => ({ prisma: prismaMock }));
