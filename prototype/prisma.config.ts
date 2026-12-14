import "dotenv/config";
import { defineConfig } from "prisma/config";

// Same selection rule as lib/prisma.ts: the test database when NODE_ENV=test.
const url =
  process.env.NODE_ENV === "test"
    ? process.env["TEST_DATABASE_URL"]
    : process.env["DATABASE_URL"];

export default defineConfig({
  schema: "prisma/schema.prisma",
  migrations: {
    path: "prisma/migrations",
  },
  datasource: {
    url,
  },
});
