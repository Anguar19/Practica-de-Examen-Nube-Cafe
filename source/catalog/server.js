const express = require('express');
const { pool } = require('./db');
const logger = require('./logger');

const app = express();

app.use(express.json());
app.use(logger('catalog'));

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

app.get('/api/catalog', async (_req, res) => {
  const r = await pool.query(
    'SELECT * FROM productos ORDER BY id'
  );

  res.json(r.rows);
});

app.get('/api/catalog/:id', async (req, res) => {
  const r = await pool.query(
    'SELECT * FROM productos WHERE id=$1',
    [req.params.id]
  );

  if (!r.rowCount) {
    return res.status(404).json({
      error: 'Producto no encontrado'
    });
  }

  res.json(r.rows[0]);
});

app.post('/api/catalog', async (req, res) => {
  const {
    nombre,
    precio,
    stock,
    descripcion
  } = req.body;

  if (!nombre || precio == null) {
    return res.status(400).json({
      error: 'nombre y precio son obligatorios'
    });
  }

  const r = await pool.query(
    `INSERT INTO productos
     (nombre, precio, stock, descripcion)
     VALUES ($1,$2,$3,$4)
     RETURNING *`,
    [
      nombre,
      precio,
      stock || 0,
      descripcion || null
    ]
  );

  res.status(201).json(r.rows[0]);
});

app.put('/api/catalog/:id', async (req, res) => {
  const {
    nombre,
    precio,
    stock,
    descripcion
  } = req.body;

  const r = await pool.query(
    `UPDATE productos
     SET
       nombre=COALESCE($1,nombre),
       precio=COALESCE($2,precio),
       stock=COALESCE($3,stock),
       descripcion=COALESCE($4,descripcion)
     WHERE id=$5
     RETURNING *`,
    [
      nombre,
      precio,
      stock,
      descripcion,
      req.params.id
    ]
  );

  if (!r.rowCount) {
    return res.status(404).json({
      error: 'Producto no encontrado'
    });
  }

  res.json(r.rows[0]);
});

app.delete('/api/catalog/:id', async (req, res) => {
  const r = await pool.query(
    'DELETE FROM productos WHERE id=$1 RETURNING id',
    [req.params.id]
  );

  if (!r.rowCount) {
    return res.status(404).json({
      error: 'Producto no encontrado'
    });
  }

  res.status(204).end();
});

app.listen(3000, () => {
  console.log('catalog escuchando en 3000');
});
