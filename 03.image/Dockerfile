# Jupyter image of the task Pods: JupyterHub + JupyterLab + the usual data packages.
# Built and pushed to ECR by jenkins/Jenkinsfile.image (tag = IMAGE_TAG parameter).
FROM python:3.12-slim-bookworm

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8 PIP_NO_CACHE_DIR=1

# nodejs / npm: configurable-http-proxy (the Hub's proxy). sudo, git, vim, less: for members.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git less vim-tiny sudo nodejs npm tini \
 && rm -rf /var/lib/apt/lists/* \
 && npm install -g configurable-http-proxy@4.5.1 \
 && npm cache clean --force

COPY requirements.txt /tmp/requirements.txt
RUN python3 -m pip install -r /tmp/requirements.txt \
 && rm -f /tmp/requirements.txt \
 && mkdir -p /etc/jupyterhub /home/jupyter \
 && jupyterhub --version && jupyter lab --version \
 && python3 -c "import boto3, pandas, pyarrow, s3fs"

EXPOSE 8000
ENTRYPOINT ["tini", "--"]
# 02.deploy/20-workload mounts the rendered config at /etc/jupyterhub.
CMD ["jupyterhub", "-f", "/etc/jupyterhub/jupyterhub_config.py"]
