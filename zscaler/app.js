const express = require('express')
const fs = require("fs")

const app = express()
const port = 9000

let def = undefined;

fs.readFile('def', 'utf-8', (err, data) => {
  if(err){
    console.error(err);
    return;
  }

  def = data
});

app.get('*', (req, res) => {

  res.send(def);
})

app.listen(port, () => {
  console.log(`Starting app listening on port ${port}`)
})