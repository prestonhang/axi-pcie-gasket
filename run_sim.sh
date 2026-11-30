#!/bin/bash
clear 

rm -rf gen/
mkdir -p gen/
cd gen/

vsim -c -do ../run.do