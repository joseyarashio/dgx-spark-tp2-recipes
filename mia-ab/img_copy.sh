#!/bin/bash
docker save tensorfold-dsv41:dsv41-mul1-tp2-d65763efadaf | ssh -o BatchMode=yes joseyarashio@10.100.184.1 docker load
echo "COPY rc=${PIPESTATUS[*]}"
ssh -o BatchMode=yes joseyarashio@10.100.184.1 "docker image inspect -f '{{.Id}}' tensorfold-dsv41:dsv41-mul1-tp2-d65763efadaf"
