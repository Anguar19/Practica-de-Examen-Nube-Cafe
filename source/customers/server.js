const express = require('express');
const { pool } = require('./db');
const logger = require('./logger');

const app = express();

app.use(express.json());
app.use(logger('customers'));

const KEY = process.env.ENC_KEY;

app.get('/healthz', async (_req, res) => {
  try {
    await pool.query('SELECT 1');
    res.json({ status: 'ok' });
  } catch {
    res.status(503).json({ status: 'degraded' });
  }
});

app.get('/readyz', async (_req, res) => {
  try {
    await pool.query('SELECT 1');
    res.json({ status: 'ok' });
  } catch {
    res.status(503).json({ status: 'not-ready' });
  }
});

app.get('/api/customers', async (_req, res) => {
  const r = await pool.query(
    `SELECT
       id,
       nombre,
       email,
       pgp_sym_decrypt(
         identidad_cifrada,
         $1
       ) AS numero_identidad
     FROM clientes
     ORDER BY id`,
    [KEY]
  );

  res.json(r.rows);
});

app.get('/api/customers/:id', async (req, res) => {
  const r = await pool.query(
    `SELECT
       id,
       nombre,
       email,
       pgp_sym_decrypt(
         identidad_cifrada,
         $1
       ) AS numero_identidad
     FROM clientes
     WHERE id=$2`,
    [
      KEY,
      req.params.id
    ]
  );

  if (!r.rowCount) {
    return res.status(404).json({
      error: 'Cliente no encontrado'
    });
  }

  res.json(r.rows[0]);
});

app.post('/api/customers', async (req, res) => {
  const {
    nombre,
    email,
    numero_identidad
  } = req.body;

  if (!nombre || !email || !numero_identidad) {
    return res.status(400).json({
      error:
        'nombre, email y numero_identidad son obligatorios'
    });
  }

  try {
    const r = await pool.query(
      `INSERT INTO clientes
       (
         nombre,
         email,
         identidad_cifrada
       )
       VALUES (
         $1,
         $2,
         pgp_sym_encrypt($3,$4)
       )
       RETURNING
         id,
         nombre,
         email,
         pgp_sym_decrypt(
           identidad_cifrada,
           $4
         ) AS numero_identidad`,
      [
        nombre,
        email,
        numero_identidad,
        KEY
      ]
    );

    res.status(201).json(r.rows[0]);

  } catch (e) {

    if (e.code === '23505') {
      return res.status(409).json({
        error: 'El email ya esta registrado'
      });
    }

    throw e;
  }
});

app.put('/api/customers/:id', async (req, res) => {
  const {
    nombre,
    email,
    numero_identidad
  } = req.body;

  const r = await pool.query(
    `UPDATE clientes
     SET
       nombre=COALESCE($1,nombre),
       email=COALESCE($2,email),

       identidad_cifrada =
         CASE
           WHEN $3::text IS NULL
           THEN identidad_cifrada
           ELSE pgp_sym_encrypt($3,$4)
         END

     WHERE id=$5

     RETURNING
       id,
       nombre,
       email,
       pgp_sym_decrypt(
         identidad_cifrada,
         $4
       ) AS numero_identidad`,
    [
      nombre,
      email,
      numero_identidad || null,
      KEY,
      req.params.id
    ]
  );

  if (!r.rowCount) {
    return res.status(404).json({
      error: 'Cliente no encontrado'
    });
  }

  res.json(r.rows[0]);
});

app.delete('/api/customers/:id', async (req, res) => {
  const r = await pool.query(
    'DELETE FROM clientes WHERE id=$1 RETURNING id',
    [req.params.id]
  );

  if (!r.rowCount) {
    return res.status(404).json({
      error: 'Cliente no encontrado'
    });
  }

  res.status(204).end();
});

app.listen(3000, () => {
  console.log('customers escuchando en 3000');
});
