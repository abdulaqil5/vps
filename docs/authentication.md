# Authentication Architecture Guide

This guide covers building a stateless, secure authentication flow using **Argon2id** for password hashing, **JWT tokens**, and **HTTP-only secure cookies**.

---

## Architecture Overview

| Layer | Technology | Purpose |
|---|---|---|
| Password Storage | `argon2id` | Quantum & ASIC-resistant one-way hashing |
| Session Handling | HTTP-only Cookies | Immunity to XSS token theft |
| API Verification | JWT (HS256 or RS256) | Stateless authorization |
| Protection Layer | Route Middleware | Validates claims before controller execution |

---

## 1. Password Hashing with Argon2

Never store plain-text passwords. Use the `argon2` npm package:

```typescript
import argon2 from 'argon2';

// Hash password on user creation
export async function hashPassword(password: string): Promise<string> {
  return argon2.hash(password, {
    type: argon2.argon2id,
    memoryCost: 65536,  // 64 MB
    timeCost: 3,        // 3 iterations
    parallelism: 4,
  });
}

// Verify password on login
export async function verifyPassword(hash: string, plainText: string): Promise<boolean> {
  return argon2.verify(hash, plainText);
}
```

---

## 2. JWT Generation & Verification

Generate a cryptographically secure 64-byte secret key:
```bash
node -e "console.log(require('crypto').randomBytes(64).toString('hex'))"
```

In your application:
```typescript
import jwt from 'jsonwebtoken';

const SECRET = process.env.JWT_SECRET!;

export function generateToken(payload: { userId: number; role: string }): string {
  return jwt.sign(payload, SECRET, {
    expiresIn: '7d',
    algorithm: 'HS256',
  });
}

export function verifyToken(token: string) {
  return jwt.verify(token, SECRET) as { userId: number; role: string };
}
```

---

## 3. Cookie Storage Attributes

When sending the token in the HTTP response:

```typescript
res.setHeader('Set-Cookie', [
  `token=${token}; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=${7 * 24 * 60 * 60}`,
]);
```

- **`HttpOnly`:** Blocks JavaScript `document.cookie` reads, mitigating XSS attacks.
- **`Secure`:** Ensures the cookie is only transmitted over TLS/HTTPS.
- **`SameSite=Strict`:** Blocks cross-site requests, mitigating CSRF attacks.
- **`Max-Age`:** Explicit expiration time (7 days).
